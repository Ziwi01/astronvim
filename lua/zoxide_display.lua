-- Zoxide picker with paths that keep the target directory visible.
-- telescope-zoxide shows raw paths, so Telescope cuts long ones on the right.
-- `shorten` fits a path to the results width: "~" for home, then directories
-- (git roots last) abbreviated left to right to their shortest prefix unique
-- among siblings, as powerlevel10k does, then leading segments dropped. The
-- last segment is never shortened.
local M = {}

local ellipsis = require("no_nerd_fonts").enabled and "..." or "…"

local cache = {}

function M.reset_cache() cache = { dirs = {}, roots = {}, shown = {} } end
M.reset_cache()

---@param dir string
---@return string[]|nil
local function list_dirs(dir)
  if cache.dirs[dir] == nil then
    local names = false
    local handle = vim.uv.fs_scandir(dir)
    if handle then
      names = {}
      while true do
        local name, kind = vim.uv.fs_scandir_next(handle)
        if not name then break end
        if kind == "directory" or kind == "link" then names[#names + 1] = name end
      end
    end
    cache.dirs[dir] = names
  end
  return cache.dirs[dir] or nil
end

---@param abs string
---@return boolean
local function is_repo_root(abs)
  if cache.roots[abs] == nil then cache.roots[abs] = vim.uv.fs_stat(abs .. "/.git") ~= nil end
  return cache.roots[abs]
end

--- Shortest prefix of `name` that no other entry of `siblings` starts with;
--- the whole name when a sibling starts with all of it, the first character
--- when the siblings are unknown.
---@param name string
---@param siblings string[]|nil
---@return string
local function unique_prefix(name, siblings)
  local len = vim.fn.strchars(name)
  if not siblings then return vim.fn.strcharpart(name, 0, 1) end
  for n = 1, len - 1 do
    local prefix = vim.fn.strcharpart(name, 0, n)
    local clash = false
    for _, sibling in ipairs(siblings) do
      if sibling ~= name and vim.startswith(sibling, prefix) then
        clash = true
        break
      end
    end
    if not clash then return prefix end
  end
  return name
end

--- `path` fitted to `width` display columns where possible.
---@param path string
---@param width integer
---@param opts? { home?: string, list_dirs?: fun(dir: string): string[]|nil, is_repo_root?: fun(abs: string): boolean }
---@return string
function M.shorten(path, width, opts)
  opts = opts or {}
  local home = opts.home or vim.env.HOME
  local ls = opts.list_dirs or list_dirs
  local root = opts.is_repo_root or is_repo_root

  path = path:gsub("(.)/+$", "%1")
  local head, rest = "", path:sub(2)
  if path == "/" then return "/" end
  if home and home ~= "" and home ~= "/" then
    if path == home then return "~" end
    if vim.startswith(path, home .. "/") then
      head, rest = "~", path:sub(#home + 2)
    end
  end

  local names = vim.split(rest, "/", { plain = true })
  local shown = vim.deepcopy(names)
  local function join(from)
    local parts = vim.list_slice(shown, from or 1)
    if from and from > 1 then return ellipsis .. "/" .. table.concat(parts, "/") end
    return head .. "/" .. table.concat(parts, "/")
  end
  local function fits(s) return vim.api.nvim_strwidth(s) <= width end

  if fits(join()) then return join() end

  local base = head == "~" and home or ""
  local parents, abs = {}, {}
  for i, name in ipairs(names) do
    parents[i] = i == 1 and (base == "" and "/" or base) or abs[i - 1]
    abs[i] = (i == 1 and base or abs[i - 1]) .. "/" .. name
  end

  local order, anchors = {}, {}
  for i = 1, #names - 1 do
    table.insert(root(abs[i]) and anchors or order, i)
  end
  vim.list_extend(order, anchors)

  for _, i in ipairs(order) do
    shown[i] = unique_prefix(names[i], ls(parents[i]))
    if fits(join()) then return join() end
  end

  for from = 2, #shown do
    if fits(join(from)) or from == #shown then return join(from) end
  end
  return join()
end

--- Width available to an entry in the current picker's results window.
---@return integer
local function results_width()
  local status = require("telescope.state").get_status(vim.api.nvim_get_current_buf())
  if not (status and status.layout and status.picker) then return math.huge end
  return vim.api.nvim_win_get_width(status.layout.results.winid) - #status.picker.selection_caret - 2
end

--- Open telescope-zoxide's list with shortened paths.
---@param opts? table passed to the extension
function M.open(opts)
  M.reset_cache()
  local finders = require "telescope.finders"
  local new_table = finders.new_table
  finders.new_table = function(spec)
    local make_entry = spec.entry_maker
    spec.entry_maker = function(line)
      local entry = make_entry(line)
      entry.display = function(e)
        local width = results_width()
        local key = width .. "\0" .. e.path
        if not cache.shown[key] then cache.shown[key] = M.shorten(e.path, width) end
        return cache.shown[key]
      end
      return entry
    end
    return new_table(spec)
  end
  local ok, err = pcall(require("telescope").extensions.zoxide.list, opts)
  finders.new_table = new_table
  if not ok then error(err, 0) end
end

return M
