local t = require("tests.harness")
local enter = require("picolsp.enter")

local function split_text(text)
  local lines = {}
  local start = 1
  local i = 1
  while i <= #text do
    local b = text:byte(i)
    if b == 13 or b == 10 then
      lines[#lines + 1] = text:sub(start, i - 1)
      if b == 13 and text:byte(i + 1) == 10 then
        i = i + 2
      else
        i = i + 1
      end
      start = i
    else
      i = i + 1
    end
  end
  if start <= #text then
    lines[#lines + 1] = text:sub(start)
  end
  return lines
end

local function load_cases()
  local root = vim.g.picolsp_plugin_root or vim.fn.getcwd()
  local path = root .. "/tests/fixtures/enter_cases.json"
  local f = assert(io.open(path, "r"))
  local raw = f:read("*a")
  f:close()
  return vim.json.decode(raw).cases
end

t.test("enter classifier matches shared fixtures", function()
  local cases = load_cases()
  local checked = 0
  for _, case in ipairs(cases) do
    local lines = split_text(case.text)
    local opts = { tab_size = case.tabSize, insert_spaces = case.insertSpaces }
    local plan = enter.plan(lines, case.isCart, case.line, case.character, opts)
    local expected = case.expected
    if expected.status == "apply" then
      t.ok(plan ~= nil, case.name .. ": expected apply plan")
      t.eq(plan.action ~= "pass", true, case.name .. ": action must not be pass")
      local expected_lines = enter._split_replacement_lines(expected.edits[1].newText)
      t.eq(#plan.replacement_lines, #expected_lines, case.name .. ": replacement line count")
      for i = 1, #expected_lines do
        t.eq(plan.replacement_lines[i], expected_lines[i], case.name .. ": replacement line " .. i)
      end
      t.eq(plan.end_column, expected.edits[1].endCharacter, case.name .. ": edit end column")
      t.eq(plan.cursor_line, expected.cursor.line, case.name .. ": cursor line")
      t.eq(plan.cursor_column, expected.cursor.character, case.name .. ": cursor column")
    else
      t.eq(plan, nil, case.name .. ": expected pass")
    end
    if expected.indentAfter ~= nil and expected.indentAfter ~= vim.NIL then
      t.eq(enter.indent(lines, case.isCart, case.line, opts), expected.indentAfter, case.name .. ": indentAfter")
    end
    checked = checked + 1
  end
  t.eq(checked, #cases, "all fixtures checked")
  t.ok(checked >= 45, "common fixture count")
end)

t.test("enter classifier handles incomplete and unicode inputs safely", function()
  local samples = {
    "",
    "if",
    "if (",
    "--[[\nif x then",
    "local s = [[\nif x then]]",
    "\255\0\254if x then",
  }
  for _, text in ipairs(samples) do
    local lines = split_text(text)
    for line_index = 0, #lines do
      enter.plan(lines, false, line_index, #(lines[line_index + 1] or ""), { tab_size = 2, insert_spaces = true })
      enter.indent(lines, false, line_index, { tab_size = 2, insert_spaces = true })
    end
  end
  t.eq(enter._utf16_units("a\195\169\240\159\152\128"), 4, "utf16 units")
  t.eq(enter._byte_col_to_lsp_char("a\195\169x", 3, "utf-16"), 2, "lsp char conversion")
  local bom_lines = { "\239\187\191if x then" }
  local bom_plan = enter.plan(bom_lines, false, 0, #bom_lines[1], { tab_size = 2, insert_spaces = true })
  t.ok(bom_plan ~= nil, "BOM plan")
  t.eq(#bom_plan.replacement_lines, 3, "BOM replacement lines")
  t.eq(bom_plan.replacement_lines[2], "  ", "BOM body indent excludes BOM")
  t.eq(bom_plan.replacement_lines[3], "end", "BOM closer excludes BOM")
  t.eq(enter.indent(bom_lines, false, 0, { tab_size = 2, insert_spaces = true }), "  ", "BOM indent")
end)

t.test("enter response validation handles apply/pass/malformed", function()
  local lines = { "if x then" }
  local status, edits, cursor = enter.validate_response({
    protocolVersion = 1,
    status = "apply",
    edits = {
      {
        range = { start = { line = 0, character = 9 }, ["end"] = { line = 0, character = 9 } },
        newText = "\n  \nend",
      },
    },
    cursor = { line = 1, character = 2 },
  }, lines, "utf-16")
  t.eq(status, "apply", "apply status")
  t.eq(#edits, 1, "apply edit count")
  t.eq(edits[1].start_col, 9, "apply edit column")
  t.eq(cursor.line, 1, "apply cursor line")
  t.eq(cursor.col, 2, "apply cursor col")

  local pass_status, pass_edits = enter.validate_response({ protocolVersion = 1, status = "pass" }, lines, "utf-16")
  t.eq(pass_status, "pass", "pass status")
  t.eq(pass_edits, nil, "pass edits")

  local bad_cases = {
    nil,
    "nope",
    { protocolVersion = 2, status = "pass" },
    { protocolVersion = 1, status = "other" },
    { protocolVersion = 1, status = "apply", edits = {}, cursor = { line = 0, character = 0 } },
    { protocolVersion = 1, status = "apply", edits = { { range = { start = { line = 2, character = 0 }, ["end"] = { line = 2, character = 0 } }, newText = "x" } }, cursor = { line = 0, character = 0 } },
    { protocolVersion = 1, status = "apply", edits = { { range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } }, newText = "x" } }, cursor = { line = 0, character = 99 } },
  }
  for i, response in ipairs(bad_cases) do
    local s = enter.validate_response(response, lines, "utf-16")
    t.eq(s, nil, "bad response " .. i)
  end
end)

local function write_file(path, data)
  local f = assert(io.open(path, "w"))
  f:write(data)
  f:close()
end

local function setup_plugin(extra)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local exe = dir .. "/picolsp"
  write_file(exe, "#!/bin/sh\nexit 0\n")
  vim.uv.fs_chmod(exe, 493)
  local opts = { cmd = exe, log_file = dir .. "/picolsp.log" }
  for k, v in pairs(extra or {}) do
    opts[k] = v
  end
  require("picolsp").setup(opts)
  vim.lsp.enable("picolsp", false)
end

local function make_buf(ft, lines)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = 1000
  vim.api.nvim_win_set_buf(0, buf)
  vim.bo[buf].filetype = ft
  return buf
end

local function set_cursor(row, col)
  local old = vim.wo.virtualedit
  vim.wo.virtualedit = "onemore"
  vim.api.nvim_win_set_cursor(0, { row, col })
  vim.wo.virtualedit = old
end

local function has_smart_map(bufnr)
  for _, item in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "i")) do
    if item.desc == "PicoLSP smart enter" then
      return true
    end
  end
  return false
end

local function with_fake_client(handler, fn)
  local pico = require("picolsp")
  local state = pico._state
  local original = vim.lsp.get_clients
  local calls = {}
  local fake = {
    id = 9001,
    offset_encoding = "utf-16",
    request_sync = function(self, method, params, timeout, bufnr)
      calls[#calls + 1] = { method = method, params = params, timeout = timeout, bufnr = bufnr }
      return handler(self, method, params, timeout, bufnr)
    end,
  }
  state.client_info[9001] = { editing_versions = { 1 } }
  vim.lsp.get_clients = function(opts)
    if type(opts) == "table" and opts.name == "picolsp" then
      return { fake }
    end
    return original(opts)
  end
  local ok, result = pcall(fn, { fake = fake, calls = calls, state = state })
  vim.lsp.get_clients = original
  state.client_info[9001] = nil
  if not ok then
    error(result)
  end
  return result
end

t.test("smart enter edits buffers and positions cursor", function()
  setup_plugin()
  local pico = require("picolsp")
  local buf = make_buf("pico8-lua", { "function f()" })
  vim.bo[buf].shiftwidth = 2
  vim.bo[buf].expandtab = true
  set_cursor(1, 12)
  t.ok(has_smart_map(buf), "smart enter mapping installed for pico8")
  t.eq(pico._smart_enter(buf), true, "function opener handled")
  t.eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"), "function f()|  |end", "function edit lines")
  t.eq(vim.inspect(vim.api.nvim_win_get_cursor(0)), vim.inspect({ 2, 2 }), "function cursor")
  -- Undo restores the original single line.
  vim.cmd("undo")
  t.eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"), "function f()", "undo restores line")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  buf = make_buf("pico8-lua", { "if (x) y = 1" })
  vim.bo[buf].shiftwidth = 2
  vim.bo[buf].expandtab = true
  set_cursor(1, #"if (x) y = 1")
  t.eq(pico._smart_enter(buf), true, "shorthand handled")
  t.eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"), "if (x) y = 1|", "shorthand no closer")
  t.eq(vim.inspect(vim.api.nvim_win_get_cursor(0)), vim.inspect({ 2, 0 }), "shorthand cursor")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  buf = make_buf("pico8-lua", { "repeat" })
  vim.bo[buf].shiftwidth = 2
  vim.bo[buf].expandtab = true
  set_cursor(1, 6)
  t.eq(pico._smart_enter(buf), true, "repeat handled")
  t.eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"), "repeat|  |until", "repeat edit")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  buf = make_buf("pico8", { "pico-8 cartridge // http://www.pico-8.com", "version 43", "__lua__", "if x then" })
  set_cursor(1, #"pico-8 cartridge // http://www.pico-8.com")
  t.eq(pico._smart_enter(buf), false, "cart header pass")
  t.eq(#vim.api.nvim_buf_get_lines(buf, 0, -1, false), 4, "cart header unchanged")
  set_cursor(4, 9)
  t.eq(pico._smart_enter(buf), true, "cart lua opener handled")
  t.eq(#vim.api.nvim_buf_get_lines(buf, 0, -1, false), 6, "cart lua inserted lines")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("smart enter setting and plain lua boundaries", function()
  setup_plugin({ smart_enter = false })
  local pico = require("picolsp")
  local buf = make_buf("pico8-lua", { "if x then" })
  set_cursor(1, 9)
  t.eq(has_smart_map(buf), false, "mapping not installed when smart_enter=false")
  t.eq(vim.bo[buf].indentexpr, "v:lua.require'picolsp.enter'.indentexpr()", "indentexpr still installed")
  t.ok(pcall(vim.fn.eval, vim.bo[buf].indentexpr), "indentexpr expression evaluates")
  t.eq(pico._smart_enter(buf), false, "smart_enter disabled prevents edit")
  t.eq(#vim.api.nvim_buf_get_lines(buf, 0, -1, false), 1, "buffer unchanged when disabled")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  setup_plugin()
  buf = make_buf("lua", { "if x then" })
  t.eq(has_smart_map(buf), false, "plain lua gets no smart enter map")
  t.ok(vim.bo[buf].indentexpr ~= "v:lua.require'picolsp.enter'.indentexpr()", "plain lua indentexpr untouched")
  set_cursor(1, 9)
  t.eq(pico._smart_enter(buf), false, "plain lua smart enter bypassed")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("indentexpr handles openers, clauses, shorthand, and boundaries", function()
  setup_plugin()
  local enter_mod = require("picolsp.enter")
  local buf = make_buf("pico8-lua", { "if x then", "" })
  vim.bo[buf].shiftwidth = 2
  vim.bo[buf].expandtab = true
  t.eq(enter_mod._indentexpr_for(buf, 2), 2, "if opener indent")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "if (x) y = 1", "" })
  t.eq(enter_mod._indentexpr_for(buf, 2), 0, "shorthand no indent")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "  if (x) y = 1", "" })
  t.eq(enter_mod._indentexpr_for(buf, 2), 2, "indented shorthand keeps indent")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "if x then", "  a=1", "elseif y then", "" })
  t.eq(enter_mod._indentexpr_for(buf, 4), 2, "elseif clause indent")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "if x then", "  a=1", "end" })
  t.eq(enter_mod._indentexpr_for(buf, 3), 0, "end dedent")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "repeat", "  a=1", "until x" })
  t.eq(enter_mod._indentexpr_for(buf, 3), 0, "until dedent")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "--[[", "", "]]" })
  t.eq(enter_mod._indentexpr_for(buf, 2), -1, "long comment keeps indent")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  buf = make_buf("pico8", { "pico-8 cartridge // http://www.pico-8.com", "version 43", "__lua__", "if x then", "" })
  vim.bo[buf].shiftwidth = 2
  vim.bo[buf].expandtab = true
  t.eq(enter_mod._indentexpr_for(buf, 5), 2, "cart lua opener indent")
  t.eq(enter_mod._indentexpr_for(buf, 2), -1, "cart header keeps indent")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  buf = make_buf("pico8-lua", { "\tfunction f()", "" })
  vim.bo[buf].shiftwidth = 4
  vim.bo[buf].tabstop = 4
  vim.bo[buf].expandtab = false
  t.eq(enter_mod._indentexpr_for(buf, 2), 8, "tabbed opener indent")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("smart enter uses server helper and falls back correctly", function()
  setup_plugin()
  local pico = require("picolsp")
  local apply_response = {
    protocolVersion = 1,
    status = "apply",
    edits = {
      {
        range = { start = { line = 0, character = 9 }, ["end"] = { line = 0, character = 9 } },
        newText = "\n  \nend",
      },
    },
    cursor = { line = 1, character = 2 },
  }

  with_fake_client(function(_, method, params, timeout)
    t.eq(method, "picolsp/enter", "helper method")
    t.eq(timeout, 100, "helper timeout")
    t.eq(params.textDocument.version, 1, "helper document version")
    t.eq(params.position.line, 0, "helper line")
    t.eq(params.position.character, 9, "helper character")
    t.eq(params.options.tabSize, 2, "helper tabSize")
    t.eq(params.options.insertSpaces, true, "helper insertSpaces")
    return { result = apply_response }
  end, function()
    local buf = make_buf("pico8-lua", { "if x then" })
    vim.bo[buf].shiftwidth = 2
    vim.bo[buf].expandtab = true
    set_cursor(1, 9)
    t.eq(pico._smart_enter(buf), true, "server apply handled")
    t.eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"), "if x then|  |end", "server apply lines")
    t.eq(vim.inspect(vim.api.nvim_win_get_cursor(0)), vim.inspect({ 2, 2 }), "server apply cursor")
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  -- Authoritative pass skips the local classifier even on an opener line.
  with_fake_client(function()
    return { result = { protocolVersion = 1, status = "pass" } }
  end, function()
    local buf = make_buf("pico8-lua", { "if x then" })
    set_cursor(1, 9)
    t.eq(pico._smart_enter(buf), false, "server pass returned false")
    t.eq(#vim.api.nvim_buf_get_lines(buf, 0, -1, false), 1, "server pass left buffer unchanged")
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  local fallback_cases = {
    { name = "error", handler = function() return { err = { code = -32603, message = "boom" } } end },
    { name = "nil timeout", handler = function() return nil, "timeout" end },
    { name = "throw", handler = function() error("rpc failed") end },
    { name = "malformed", handler = function() return { result = { protocolVersion = 99, status = "apply" } } end },
  }
  for _, case in ipairs(fallback_cases) do
    with_fake_client(case.handler, function()
      local buf = make_buf("pico8-lua", { "if x then" })
      vim.bo[buf].shiftwidth = 2
      vim.bo[buf].expandtab = true
      set_cursor(1, 9)
      t.eq(pico._smart_enter(buf), true, case.name .. ": local fallback handled")
      t.eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"), "if x then|  |end", case.name .. ": local fallback lines")
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end)
  end

  -- Stale version/change discards the response and evaluates locally.
  with_fake_client(function(_, _, _, _, bufnr)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "while x do" })
    set_cursor(1, 10)
    return { result = apply_response }
  end, function()
    local buf = make_buf("pico8-lua", { "if x then" })
    vim.bo[buf].shiftwidth = 2
    vim.bo[buf].expandtab = true
    set_cursor(1, 9)
    t.eq(pico._smart_enter(buf), true, "stale falls back locally")
    t.eq(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "|"), "while x do|  |end", "stale local lines")
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  -- Capability absent: request is not sent, local fallback runs.
  with_fake_client(function()
    error("request_sync should not be called without capability")
  end, function(ctx)
    ctx.state.client_info[9001] = { editing_versions = {} }
    local buf = make_buf("pico8-lua", { "if x then" })
    vim.bo[buf].shiftwidth = 2
    vim.bo[buf].expandtab = true
    set_cursor(1, 9)
    t.eq(pico._smart_enter(buf), true, "no capability local fallback")
    t.eq(#ctx.calls, 0, "no helper request without capability")
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)

  -- Snippet guard leaves the buffer untouched.
  local original_active = vim.snippet.active
  vim.snippet.active = function()
    return true
  end
  local buf = make_buf("pico8-lua", { "if x then" })
  set_cursor(1, 9)
  t.eq(pico._smart_enter(buf), false, "snippet guard bypasses smart enter")
  t.eq(#vim.api.nvim_buf_get_lines(buf, 0, -1, false), 1, "snippet guard leaves buffer")
  vim.snippet.active = original_active
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)
