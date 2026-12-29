local t = require("tests.harness")
local config = require("picolsp.config")
local statusline = require("picolsp.statusline")
local uri_util = require("picolsp.uri")

local function write_file(path, data)
  local f = assert(io.open(path, "w"))
  f:write(data)
  f:close()
end

local function valid_edit(text)
  return {
    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
    newText = text,
  }
end

local function make_buffer(name, lines)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or { "x=1" })
  return buf
end

-- Unit tests use stub server executables and manually invoke on_attach; keep
-- LSP auto-attach disabled so stale stub clients cannot leak into later tests.
local function setup_unit(opts)
  require("picolsp").setup(opts)
  vim.lsp.enable("picolsp", false)
  -- Neovim 0.11/0.12 schedules root_dir start callbacks; flush them and stop
  -- any stub clients before the next test changes the config.
  vim.wait(50, function()
    return false
  end, 10)
  for _, client in ipairs(vim.lsp.get_clients({ name = "picolsp" })) do
    client:stop(true)
  end
end

t.test("repeated setup replaces stale settings and capabilities", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local exe = dir .. "/picolsp"
  write_file(exe, "#!/bin/sh\nexit 0\n")
  vim.uv.fs_chmod(exe, 493)
  setup_unit({
    cmd = exe,
    log_file = dir .. "/log/picolsp.log",
    settings = { budget = { warningThreshold = 95 } },
  })
  local first = vim.lsp.config["picolsp"]
  t.eq(first.settings.picolsp.budget.warningThreshold, 95)
  t.ok(first.capabilities.experimental.picolsp ~= nil, "budget capability advertised")
  t.ok(first.capabilities.experimental.picolsp.budget ~= nil, "budget capability present")
  t.ok(first.capabilities.experimental.picolsp.editing ~= nil, "editing capability present")
  setup_unit({
    cmd = exe,
    log_file = dir .. "/log/picolsp.log",
    settings = { experimental = { budgetNotifications = false }, budget = {} },
  })
  local second = vim.lsp.config["picolsp"]
  t.eq(second.settings.picolsp.budget.warningThreshold, nil, "old setting removed on setup")
  t.eq(second.settings.picolsp.experimental.budgetNotifications, false)
  t.eq(second.capabilities.experimental.picolsp.budget, nil, "old budget capability removed on setup")
  t.ok(second.capabilities.experimental.picolsp.editing ~= nil, "editing capability remains advertised")
  -- Restore defaults for following tests.
  setup_unit({ cmd = exe, log_file = dir .. "/log/picolsp.log" })
end)

t.test("root_dir_for falls back to buffer directory for new pico8 buffers", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local buf = make_buffer(dir .. "/new.p8", { "" })
  vim.bo[buf].filetype = "pico8"
  local root_dir = vim.lsp.config["picolsp"].root_dir
  local captured = nil
  root_dir(buf, function(root)
    captured = root
  end)
  t.eq(vim.fs.normalize(captured or ""), vim.fs.normalize(dir))
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("save hook preserves user BufWrite and FileWrite autocmds", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local exe = dir .. "/picolsp"
  write_file(exe, "#!/bin/sh\nexit 0\n")
  vim.uv.fs_chmod(exe, 493)
  setup_unit({ cmd = exe, log_file = dir .. "/picolsp.log" })
  local path = dir .. "/game.p8"
  local buf = make_buffer(path, { "x=1", "y=2" })
  vim.bo[buf].filetype = "pico8"
  vim.bo[buf].modified = true
  vim.lsp.config["picolsp"].on_attach({}, buf)
  local counts = { BufWritePre = 0, BufWritePost = 0 }
  local group = vim.api.nvim_create_augroup("PicoLSPTestWriteAutocmds", { clear = true })
  for event in pairs(counts) do
    vim.api.nvim_create_autocmd(event, {
      group = group,
      buffer = buf,
      callback = function()
        counts[event] = counts[event] + 1
      end,
    })
  end
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("write")
  end)
  for event, count in pairs(counts) do
    t.ok(count > 0, "expected user " .. event .. " autocmd to fire")
  end
  local file_events = { FileWritePre = 0, FileWritePost = 0 }
  for event in pairs(file_events) do
    vim.api.nvim_create_autocmd(event, {
      group = group,
      callback = function()
        file_events[event] = file_events[event] + 1
      end,
    })
  end
  local partial = dir .. "/partial.txt"
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("1write! " .. vim.fn.fnameescape(partial))
  end)
  vim.api.nvim_del_augroup_by_id(group)
  for event, count in pairs(file_events) do
    t.ok(count > 0, "expected user " .. event .. " autocmd to fire")
  end
  local f = assert(io.open(path, "r"))
  local data = f:read("*a")
  f:close()
  t.contains(data, "x=1")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("save hook does not re-enter another BufWriteCmd handler", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local exe = dir .. "/picolsp"
  write_file(exe, "#!/bin/sh\nexit 0\n")
  vim.uv.fs_chmod(exe, 493)
  setup_unit({ cmd = exe, log_file = dir .. "/picolsp.log" })
  local path = dir .. "/game.p8"
  local buf = make_buffer(path, { "x=1" })
  vim.bo[buf].filetype = "pico8"
  vim.bo[buf].modified = true
  vim.lsp.config["picolsp"].on_attach({}, buf)
  local calls = { other = 0, pre = 0, post = 0 }
  local group = vim.api.nvim_create_augroup("PicoLSPTestOtherWriteCmd", { clear = true })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group,
    buffer = buf,
    callback = function()
      calls.other = calls.other + 1
    end,
  })
  for _, event in ipairs({ "BufWritePre", "BufWritePost" }) do
    vim.api.nvim_create_autocmd(event, {
      group = group,
      buffer = buf,
      callback = function()
        calls[event == "BufWritePre" and "pre" or "post"] = calls[event == "BufWritePre" and "pre" or "post"] + 1
      end,
    })
  end
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("write")
  end)
  vim.api.nvim_del_augroup_by_id(group)
  t.eq(calls.other, 1, "other BufWriteCmd handler runs once for the outer write")
  t.ok(calls.pre > 0 and calls.post > 0, "user write events still fire")
  t.eq(vim.bo[buf].modified, false, "buffer clean after save")
  local f = assert(io.open(path, "r"))
  local data = f:read("*a")
  f:close()
  t.contains(data, "x=1", "save hook wrote the buffer")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("format and code action save hooks validate results and apply edits once", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local buf = make_buffer(dir .. "/a@b,c'dé.p8", { "x=1" })
  local nvim_uri = vim.uri_from_bufnr(buf)
  local server_uri = uri_util.canonical(nvim_uri)
  local calls = { text = 0, workspace = 0 }
  local response = { result = vim.NIL }
  local client = {
    offset_encoding = "utf-8",
    request_sync = function()
      return response
    end,
  }
  local old_get_clients = vim.lsp.get_clients
  vim.lsp.get_clients = function()
    return { client }
  end
  local old_text = vim.lsp.util.apply_text_edits
  local old_workspace = vim.lsp.util.apply_workspace_edit
  local function reset_error()
    vim.lsp.util.apply_text_edits = function()
      calls.text = calls.text + 1
    end
    vim.lsp.util.apply_workspace_edit = function()
      calls.workspace = calls.workspace + 1
    end
  end
  local ok, err = pcall(function()
    -- Formatting: malformed result, nil/NIL/empty no-op, and apply errors.
    reset_error()
    response = { result = "not-an-array" }
    local formatted, ferr = pico._format_for_save(buf)
    t.eq(formatted, false)
    t.match(ferr, "malformed formatting result")
    response = { result = vim.NIL }
    formatted = pico._format_for_save(buf)
    t.eq(formatted, true)
    response = { result = {} }
    formatted = pico._format_for_save(buf)
    t.eq(formatted, true)
    response = { result = { valid_edit("y") } }
    formatted = pico._format_for_save(buf)
    t.eq(formatted, true)
    t.eq(calls.text, 1)
    reset_error()
    vim.lsp.util.apply_text_edits = function()
      error("apply boom")
    end
    formatted, ferr = pico._format_for_save(buf)
    t.eq(formatted, false)
    t.match(ferr, "apply failed")
    t.contains(ferr, "apply boom")

    -- Code actions: malformed result, no-op, current-only, and multi-URI once.
    reset_error()
    response = { result = "bad" }
    local fixed, caerr = pico._fix_for_save(buf)
    t.eq(fixed, false)
    t.match(caerr, "malformed code action result")
    response = { result = vim.NIL }
    fixed = pico._fix_for_save(buf)
    t.eq(fixed, true)
    response = { result = {} }
    fixed = pico._fix_for_save(buf)
    t.eq(fixed, true)

    reset_error()
    calls.text, calls.workspace = 0, 0
    response = {
      result = {
        {
          edit = {
            changes = {
              [server_uri] = { valid_edit("?x\n") },
            },
          },
        },
      },
    }
    fixed, caerr = pico._fix_for_save(buf)
    t.eq(fixed, true, tostring(caerr))
    t.eq(calls.text, 1, "canonical current URI applies text edits once")
    t.eq(calls.workspace, 0)

    reset_error()
    calls.text, calls.workspace = 0, 0
    response = {
      result = {
        {
          edit = {
            changes = {
              [server_uri] = { valid_edit("?x\n") },
              ["file:///tmp/other.lua"] = { valid_edit("y=2\n") },
            },
          },
        },
      },
    }
    fixed, caerr = pico._fix_for_save(buf)
    t.eq(fixed, true, tostring(caerr))
    t.eq(calls.workspace, 1, "multi-URI workspace edit applied once")
    t.eq(calls.text, 0, "current buffer not double-applied")

    reset_error()
    vim.lsp.util.apply_workspace_edit = function()
      error("workspace boom")
    end
    fixed, caerr = pico._fix_for_save(buf)
    t.eq(fixed, false)
    t.match(caerr, "apply failed")
    t.contains(caerr, "workspace boom")

    reset_error()
    response = {
      result = {
        {
          edit = {
            changes = {
              [server_uri] = { "malformed-edit" },
            },
          },
        },
      },
    }
    fixed, caerr = pico._fix_for_save(buf)
    t.eq(fixed, false)
    t.match(caerr, "malformed")
  end)
  vim.lsp.get_clients = old_get_clients
  vim.lsp.util.apply_text_edits = old_text
  vim.lsp.util.apply_workspace_edit = old_workspace
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
  if not ok then
    error(err)
  end
end)

t.test("health check does not trigger auto_download", function()
  local pico = require("picolsp")
  local downloader = require("picolsp.download")
  local old_deps = pico._state.deps
  local old_opts = pico._state.opts
  local old_ensure = downloader.ensure
  local old_health = vim.health
  local ensure_called = false
  local messages = {}
  local function record(kind)
    return function(msg)
      messages[#messages + 1] = { kind = kind, msg = tostring(msg) }
    end
  end
  vim.health = {
    start = record("start"),
    ok = record("ok"),
    warn = record("warn"),
    error = record("error"),
    info = record("info"),
  }
  pico._state.opts = config.resolve({ auto_download = true })
  pico._state.deps = {
    stdpath_data = function()
      return "/tmp/picolsp-test-data"
    end,
    stdpath_cache = function()
      return "/tmp/picolsp-test-cache"
    end,
    is_windows = function()
      return false
    end,
    exepath = function()
      return nil
    end,
    executable = function()
      return false
    end,
    exists = function()
      return false
    end,
  }
  downloader.ensure = function()
    ensure_called = true
    return nil, "health check must not download"
  end
  local ok, err = pcall(require("picolsp.health").check)
  downloader.ensure = old_ensure
  pico._state.deps = old_deps
  pico._state.opts = old_opts
  vim.health = old_health
  t.ok(ok, tostring(err))
  t.eq(ensure_called, false, "health check must not auto-download")
  local text = {}
  for _, message in ipairs(messages) do
    text[#text + 1] = message.msg
  end
  t.contains(table.concat(text, "\n"), "auto_download is enabled")
end)

t.test("budget notifications require negotiated compatibility", function()
  local pico = require("picolsp")
  statusline.reset()
  pico._state.compat = {}
  local snapshot = {
    protocolVersion = 1,
    state = "updated",
    unit = { uri = "file:///tmp/game.p8", name = "game.p8", kind = "cart" },
    tokens = { used = 1, limit = 8192, remaining = 8191, over = 0, level = "ok" },
    characters = { used = 2, limit = 65535, remaining = 65533, over = 0, level = "ok" },
  }
  pico.on_budget_notification("picolsp/budget", snapshot, { client_id = 99 })
  t.eq(next(statusline.snapshots), nil, "unknown client notification ignored")
  pico.on_budget_notification("picolsp/budget", snapshot, nil)
  t.eq(next(statusline.snapshots), nil, "missing ctx notification ignored")
  pico._state.compat[99] = { custom_enabled = false }
  pico.on_budget_notification("picolsp/budget", snapshot, { client_id = 99 })
  t.eq(next(statusline.snapshots), nil, "disabled compat notification ignored")
  pico._state.compat[99] = { custom_enabled = true }
  pico.on_budget_notification("picolsp/budget", snapshot, { client_id = 99 })
  t.ok(statusline.snapshots["file:///tmp/game.p8"] ~= nil, "enabled compat notification stored")
  pico._state.compat = {}
  statusline.reset()
end)

local function completion_stub()
  local state = { enabled = {}, get_calls = 0 }
  local old = vim.lsp.completion
  vim.lsp.completion = {
    enable = function(enable, id, bufnr, opts)
      state.enabled[#state.enabled + 1] = { enable = enable, id = id, bufnr = bufnr, opts = opts }
      return true
    end,
    get = function()
      state.get_calls = state.get_calls + 1
    end,
  }
  return state, old
end

local function has_completion_autocmd(bufnr)
  local ok, autocmds = pcall(vim.api.nvim_get_autocmds, { event = "TextChangedI", buffer = bufnr })
  if not ok then
    return false
  end
  for _, au in ipairs(autocmds) do
    if au.group_name == "PicoLSPCompletion" then
      return true
    end
  end
  return false
end

t.test("native completion is default-off and leaves completion untouched", function()
  local pico = require("picolsp")
  local completion = require("picolsp.completion")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local exe = dir .. "/picolsp"
  write_file(exe, "#!/bin/sh\nexit 0\n")
  vim.uv.fs_chmod(exe, 493)
  local stub, old_completion = completion_stub()
  local ok, err = pcall(function()
    setup_unit({ cmd = exe, log_file = dir .. "/picolsp.log" })
    local buf = make_buffer(dir .. "/completion.p8", { "x = p8-up" })
    vim.bo[buf].filetype = "pico8"
    local iskeyword = vim.bo[buf].iskeyword
    local omnifunc = vim.bo[buf].omnifunc
    local completeopt = vim.o.completeopt
    local maps_before = #vim.api.nvim_buf_get_keymap(buf, "i")
    vim.lsp.config["picolsp"].on_attach({ id = 9301, server_info = { version = "0.7.0" } }, buf)
    t.eq(#stub.enabled, 0, "enable not called when native_completion is false")
    t.eq(completion.is_active(buf), false, "completion inactive by default")
    t.eq(has_completion_autocmd(buf), false, "no completion autocmd by default")
    t.eq(#vim.api.nvim_buf_get_keymap(buf, "i"), maps_before, "no extra insert mappings")
    t.eq(vim.bo[buf].iskeyword, iskeyword)
    t.eq(vim.bo[buf].omnifunc, omnifunc)
    t.eq(vim.o.completeopt, completeopt)
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)
  completion.reset()
  vim.lsp.completion = old_completion
  pico._state.opts = config.resolve({})
  t.ok(ok, tostring(err))
end)

t.test("native completion attach is version-gated and cleanly torn down", function()
  local pico = require("picolsp")
  local completion = require("picolsp.completion")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local exe = dir .. "/picolsp"
  write_file(exe, "#!/bin/sh\nexit 0\n")
  vim.uv.fs_chmod(exe, 493)
  local stub, old_completion = completion_stub()
  local ok, err = pcall(function()
    setup_unit({ cmd = exe, native_completion = true, log_file = dir .. "/picolsp.log" })
    local buf = make_buffer(dir .. "/supported.p8", { "x = p8-up" })
    vim.bo[buf].filetype = "pico8"
    local iskeyword = vim.bo[buf].iskeyword
    local omnifunc = vim.bo[buf].omnifunc
    local maps_before = #vim.api.nvim_buf_get_keymap(buf, "i")
    local client = { id = 9302, server_info = { version = "0.7.0" } }
    vim.lsp.config["picolsp"].on_attach(client, buf)
    t.eq(#stub.enabled, 1, "built-in completion enabled for supported server")
    t.eq(stub.enabled[1].enable, true)
    t.eq(stub.enabled[1].id, 9302)
    t.eq(stub.enabled[1].bufnr, buf)
    t.eq(stub.enabled[1].opts.autotrigger, true)
    t.eq(type(stub.enabled[1].opts.convert), "function", "glyph convert shim installed")
    t.eq(completion.is_active(buf), true, "completion active for supported server")
    t.eq(has_completion_autocmd(buf), true, "targeted trigger installed")
    t.eq(#vim.api.nvim_buf_get_keymap(buf, "i"), maps_before, "no default mapping added")
    t.eq(vim.bo[buf].iskeyword, iskeyword, "iskeyword unchanged")
    t.eq(vim.bo[buf].omnifunc, omnifunc, "omnifunc unchanged")
    t.eq(vim.bo[buf].completefunc, "", "completefunc unchanged")

    for _, version in ipairs({ "0.5.0", "0.4.0", "0.6.0-rc.1", "dev" }) do
      local old_buf = make_buffer(dir .. "/old.p8", { "x = p8-up" })
      vim.bo[old_buf].filetype = "pico8"
      local before = #stub.enabled
      vim.lsp.config["picolsp"].on_attach({ id = 9303, server_info = { version = version } }, old_buf)
      t.eq(#stub.enabled, before, "unsupported server " .. version .. " not enabled")
      t.eq(completion.is_active(old_buf), false)
      t.eq(has_completion_autocmd(old_buf), false)
      pcall(vim.api.nvim_buf_delete, old_buf, { force = true })
    end
    local nil_buf = make_buffer(dir .. "/nilversion.p8", { "x = p8-up" })
    vim.bo[nil_buf].filetype = "pico8"
    local nil_before = #stub.enabled
    vim.lsp.config["picolsp"].on_attach({ id = 9304 }, nil_buf)
    t.eq(#stub.enabled, nil_before, "missing server version not enabled")
    t.eq(completion.is_active(nil_buf), false)
    pcall(vim.api.nvim_buf_delete, nil_buf, { force = true })

    -- A buffer attached before on_init is attached once serverInfo arrives.
    local pending_buf = make_buffer(dir .. "/pending.p8", { "x = p8-up" })
    vim.bo[pending_buf].filetype = "pico8"
    local pending_before = #stub.enabled
    vim.lsp.config["picolsp"].on_attach({ id = 9306 }, pending_buf)
    t.eq(completion.is_active(pending_buf), false, "pending before on_init")
    vim.lsp.config["picolsp"].on_init({ id = 9306 }, {
      serverInfo = { version = "0.7.0" },
      capabilities = { experimental = { picolsp = { budget = { versions = { 1 } } } } },
    })
    t.eq(#stub.enabled, pending_before + 1, "pending buffer attaches after on_init")
    t.eq(completion.is_active(pending_buf), true, "pending buffer completion active")
    vim.lsp.config["picolsp"].on_exit(0, 0, 9306)
    t.eq(completion.is_active(pending_buf), false, "pending client exit detaches")
    pcall(vim.api.nvim_buf_delete, pending_buf, { force = true })

    -- Missing vim.lsp.completion API is a quiet no-op.
    local active_api = vim.lsp.completion
    vim.lsp.completion = nil
    local api_buf = make_buffer(dir .. "/noapi.p8", { "x = p8-up" })
    vim.bo[api_buf].filetype = "pico8"
    vim.lsp.config["picolsp"].on_attach({ id = 9305, server_info = { version = "0.7.0" } }, api_buf)
    t.eq(completion.is_active(api_buf), false, "missing API leaves completion inactive")
    pcall(vim.api.nvim_buf_delete, api_buf, { force = true })
    vim.lsp.completion = active_api

    -- Repeat setup clears previous attachment and autocmd.
    setup_unit({ cmd = exe, native_completion = true, log_file = dir .. "/picolsp.log" })
    t.eq(completion.is_active(buf), false, "repeat setup clears old active state")
    t.eq(has_completion_autocmd(buf), false, "repeat setup clears old autocmd")
    vim.lsp.config["picolsp"].on_attach(client, buf)
    t.eq(completion.is_active(buf), true, "reattach after repeat setup")
    vim.lsp.config["picolsp"].on_exit(0, 0, client.id)
    t.eq(completion.is_active(buf), false, "client exit detaches trigger")
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end)
  completion.reset()
  vim.lsp.completion = old_completion
  pico._state.opts = config.resolve({})
  t.ok(ok, tostring(err))
end)

t.test("phase 13 startup update check schedules background download without activation", function()
  local pico = require("picolsp")
  local download = require("picolsp.download")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local data_dir = dir .. "/data"
  vim.fn.mkdir(data_dir .. "/picolsp/0.7.0", "p")
  local cached = data_dir .. "/picolsp/0.7.0/picolsp"
  write_file(cached, "#!/bin/sh\nexit 0\n")
  vim.uv.fs_chmod(cached, 493)
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return data_dir
  end
  deps.is_windows = function()
    return false
  end
  deps.goos = function()
    return "linux"
  end
  deps.goarch = function()
    return "amd64"
  end
  deps.exepath = function()
    return nil
  end
  local deferred = nil
  deps.defer = function(fn)
    deferred = fn
  end
  local old_deps = pico._state.deps
  local old_opts = pico._state.opts
  local old_check = download.check_latest_patch
  local old_notify = vim.notify
  local notes = {}
  vim.notify = function(msg, level)
    notes[#notes + 1] = { msg = tostring(msg), level = level }
  end
  local ok, err = pcall(function()
    local checked = 0
    download.check_latest_patch = function()
      checked = checked + 1
      return data_dir .. "/picolsp/0.7.1/picolsp", nil, "0.7.1"
    end
    pico._state.deps = deps
    pico.setup({ log_file = dir .. "/picolsp.log" })
    vim.lsp.enable("picolsp", false)
    t.eq(pico._state.binary, cached)
    t.eq(pico._state.binary_source, "cache")
    t.eq(pico._state.binary_version, "0.7.0")
    t.ok(deferred ~= nil, "startup check scheduled asynchronously")
    deferred()
    t.eq(checked, 1)
    t.eq(pico._state.binary, cached, "background download does not replace active binary")
    t.contains(notes[#notes].msg, "downloaded server v0.7.1")
    t.eq(notes[#notes].level, vim.log.levels.INFO)
    local info = table.concat(pico.info_lines(), "\n")
    t.contains(info, "Compatible server series: 0.7")
    t.contains(info, "Server binary source: cache")
    -- Exact pins do not schedule the background check.
    vim.fn.mkdir(data_dir .. "/picolsp/0.7.1", "p")
    local cached_061 = data_dir .. "/picolsp/0.7.1/picolsp"
    write_file(cached_061, "#!/bin/sh\nexit 0\n")
    vim.uv.fs_chmod(cached_061, 493)
    deferred = nil
    pico.setup({ server_version = "0.7.1", log_file = dir .. "/picolsp.log" })
    vim.lsp.enable("picolsp", false)
    t.eq(deferred, nil, "exact pin skips background check")
    t.eq(checked, 1)
    -- cmd override does not schedule either.
    pico.setup({ cmd = cached, log_file = dir .. "/picolsp.log" })
    vim.lsp.enable("picolsp", false)
    t.eq(deferred, nil, "cmd override skips background check")
  end)
  download.check_latest_patch = old_check
  vim.notify = old_notify
  pico._state.deps = old_deps
  pico._state.opts = old_opts
  pico.setup({ cmd = cached, log_file = dir .. "/picolsp.log" })
  vim.lsp.enable("picolsp", false)
  t.ok(ok, tostring(err))
end)
