-- Opt-in built-in LSP completion integration and targeted P8SCII alias trigger.
local config = require("picolsp.config")

local M = {}

local GROUP_NAME = "PicoLSPCompletion"
local INSERT_TEXT_FORMAT_SNIPPET = 2
local active = {} -- bufnr -> { clients = { [client_id] = true }, opts = table }
local last_trigger = {} -- bufnr -> changedtick:col:prefix
local group = nil
local group_ready = false
local triggering = false

local function api_available()
  return type(vim.lsp) == "table"
    and type(vim.lsp.completion) == "table"
    and type(vim.lsp.completion.enable) == "function"
    and type(vim.lsp.completion.get) == "function"
end

local function snippet_active()
  if vim.snippet and type(vim.snippet.active) == "function" then
    local ok, active_snippet = pcall(vim.snippet.active)
    return ok and active_snippet == true
  end
  return false
end

local function is_trigger_byte(c)
  return (c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "-"
end

--- Return the matching p8-* trigger prefix at the end of line_before, or nil.
--- next_char is the character immediately after the cursor (or "" at EOL).
function M.trigger_prefix(line_before, next_char)
  if type(line_before) ~= "string" or line_before == "" then
    return nil
  end
  if type(next_char) == "string" and next_char ~= "" and is_trigger_byte(next_char:sub(1, 1)) then
    return nil
  end
  local i = #line_before
  while i > 0 and is_trigger_byte(line_before:sub(i, i)) do
    i = i - 1
  end
  if i == #line_before then
    return nil
  end
  local token = line_before:sub(i + 1)
  if not vim.startswith(token, "p8-") then
    return nil
  end
  if i > 0 then
    local prev = line_before:sub(i, i)
    local b = string.byte(prev)
    if
      (b >= 65 and b <= 90) -- A-Z
      or (b >= 97 and b <= 122) -- a-z
      or (b >= 48 and b <= 57) -- 0-9
      or b == 95 -- _
      or b >= 128 -- non-ASCII identifier byte
      or prev == "-"
      or prev == "."
      or prev == ":"
    then
      return nil
    end
  end
  return token
end

local function deactivate_buffer(bufnr)
  active[bufnr] = nil
  last_trigger[bufnr] = nil
  if not group_ready then
    return
  end
  local group_id = group
  local function clear()
    if group_id == group and vim.api.nvim_buf_is_valid(bufnr) then
      pcall(vim.api.nvim_clear_autocmds, { group = group_id, buffer = bufnr })
    end
  end
  if vim.in_fast_event() then
    vim.schedule(clear)
  else
    clear()
  end
end

function M.detach_client(client_id, bufnr)
  local function remove(buf)
    local entry = active[buf]
    if not entry then
      return
    end
    entry.clients[client_id] = nil
    if not next(entry.clients) then
      deactivate_buffer(buf)
    end
  end
  if bufnr and bufnr ~= 0 then
    remove(bufnr)
  else
    local buffers = {}
    for buf in pairs(active) do
      buffers[#buffers + 1] = buf
    end
    for _, buf in ipairs(buffers) do
      remove(buf)
    end
  end
end

function M.reset()
  active = {}
  last_trigger = {}
  triggering = false
  group_ready = false
  group = nil
  pcall(vim.api.nvim_del_augroup_by_name, GROUP_NAME)
end

local function ensure_group()
  if group_ready then
    return group
  end
  group = vim.api.nvim_create_augroup(GROUP_NAME, { clear = true })
  vim.api.nvim_create_autocmd("LspDetach", {
    group = group,
    callback = function(args)
      local client_id = args.data and args.data.client_id
      if client_id then
        M.detach_client(client_id, args.buf)
      end
    end,
  })
  group_ready = true
  return group
end

function M.is_active(bufnr)
  return active[bufnr] ~= nil
end

--- Neovim built-in completion inserts the filtered word for plaintext TextEdit
--- items; mark glyph items (whose newText differs from the p8-* filterText) as
--- snippet format so CompleteDone expands the literal glyph TextEdit newText
--- after clearing the inserted alias. Glyphs contain no snippet metacharacters.
function M._convert_item(item)
  if
    type(item) == "table"
    and type(item.filterText) == "string"
    and vim.startswith(item.filterText, "p8-")
    and type(item.textEdit) == "table"
    and type(item.textEdit.newText) == "string"
    and item.textEdit.newText ~= item.filterText
  then
    item.insertTextFormat = INSERT_TEXT_FORMAT_SNIPPET
  end
  return {}
end

function M.attach(client, bufnr, opts, server_version)
  if type(client) ~= "table" or client.id == nil or type(bufnr) ~= "number" then
    return false
  end
  if not opts or opts.native_completion ~= true then
    return false
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  if not api_available() then
    return false
  end
  if not config.glyph_completion_supported(server_version) then
    return false
  end
  local entry = active[bufnr]
  if entry and entry.clients[client.id] then
    return true
  end
  local ok = pcall(vim.lsp.completion.enable, true, client.id, bufnr, {
    autotrigger = true,
    convert = function(item)
      return M._convert_item(item)
    end,
  })
  if not ok then
    return false
  end
  local group_id = ensure_group()
  if not entry then
    entry = { clients = {}, opts = opts }
    active[bufnr] = entry
    vim.api.nvim_create_autocmd("TextChangedI", {
      group = group_id,
      buffer = bufnr,
      callback = function()
        M._maybe_trigger(bufnr)
      end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
      group = group_id,
      buffer = bufnr,
      callback = function()
        deactivate_buffer(bufnr)
      end,
    })
  end
  entry.opts = opts
  entry.clients[client.id] = true
  return true
end

--- Run the guarded targeted trigger. deps is an optional test seam for
--- mode/pumvisible/snippet/modifiable/line/col/completion_get overrides.
function M._maybe_trigger(bufnr, deps)
  deps = deps or {}
  local entry = active[bufnr]
  if not entry or not entry.opts or entry.opts.native_completion ~= true then
    return false
  end
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_get_current_buf() ~= bufnr then
    return false
  end
  local mode = deps.mode
  if mode == nil then
    mode = vim.api.nvim_get_mode().mode
  end
  if mode ~= "i" then
    return false
  end
  local pumvisible = deps.pumvisible
  if pumvisible == nil then
    pumvisible = vim.fn.pumvisible() == 1
  end
  if pumvisible then
    return false
  end
  local snip = deps.snippet_active
  if snip == nil then
    snip = snippet_active()
  end
  if snip then
    return false
  end
  local modifiable = deps.modifiable
  if modifiable == nil then
    modifiable = vim.bo[bufnr].modifiable
  end
  if not modifiable then
    return false
  end
  local line = deps.line
  if line == nil then
    line = vim.api.nvim_get_current_line()
  end
  local col = deps.col
  if col == nil then
    col = vim.api.nvim_win_get_cursor(0)[2]
  end
  local prefix = M.trigger_prefix(line:sub(1, col), line:sub(col + 1, col + 1))
  if not prefix then
    return false
  end
  local key = tostring(vim.b[bufnr].changedtick) .. ":" .. tostring(col) .. ":" .. prefix
  if triggering or last_trigger[bufnr] == key then
    return false
  end
  triggering = true
  last_trigger[bufnr] = key
  local completion_get = deps.completion_get or vim.lsp.completion.get
  local ok = pcall(completion_get)
  triggering = false
  if not ok then
    last_trigger[bufnr] = nil
    return false
  end
  return true
end

return M
