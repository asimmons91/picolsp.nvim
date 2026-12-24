local t = require("tests.harness")
local config = require("picolsp.config")

local function write_file(path, data)
  local f = assert(io.open(path, "w"))
  f:write(data)
  f:close()
end

local function read_file(path)
  local f = assert(io.open(path, "r"))
  local data = f:read("*a")
  f:close()
  return data
end

local function edit_file(path)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

local function with_run_state(opts, jobstart, fn)
  local pico = require("picolsp")
  local old_opts = pico._state.opts
  local old_deps = pico._state.deps
  local old_notify = vim.notify
  local notifications = {}
  pico._state.opts = config.resolve(opts or {})
  pico._state.deps = { jobstart = jobstart }
  vim.notify = function(msg, level)
    notifications[#notifications + 1] = { msg = tostring(msg), level = level }
  end
  local ok, result, err = pcall(fn, notifications)
  pico._state.opts = old_opts
  pico._state.deps = old_deps
  vim.notify = old_notify
  if not ok then
    error(result)
  end
  return result, err, notifications
end

t.test("run_cart saves the current cart and launches PICO-8", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local cart = dir .. "/main.p8"
  write_file(cart, "old\n")
  local buf = edit_file(cart)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "x=2" })
  vim.bo[buf].modified = true
  local calls = {}
  local result, err = with_run_state({ pico8_cmd = "/opt/pico8" }, function(cmd, opts)
    calls.cmd = cmd
    calls.opts = opts
    return 42
  end, function()
    return pico.run_cart()
  end)
  local expected = vim.fs.normalize(vim.fn.fnamemodify(cart, ":p"))
  t.eq(result, expected)
  t.eq(err, nil)
  t.contains(read_file(cart), "x=2")
  t.eq(calls.cmd[1], "/opt/pico8")
  t.eq(calls.cmd[2], "-run")
  t.eq(calls.cmd[3], expected)
  t.eq(calls.opts.detach, true)
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("run_cart finds the nearest cart from an included lua buffer", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/src", "p")
  local cart = dir .. "/main.p8"
  write_file(cart, "cart\n")
  local lib = dir .. "/src/lib.lua"
  write_file(lib, "x=1\n")
  local buf = edit_file(lib)
  local calls = {}
  local old_env = vim.env.PICO8
  vim.env.PICO8 = "/env/pico8"
  local result, err = with_run_state({}, function(cmd, opts)
    calls.cmd = cmd
    calls.opts = opts
    return 7
  end, function()
    return pico.run_cart()
  end)
  vim.env.PICO8 = old_env
  local expected = vim.fs.normalize(vim.fn.fnamemodify(cart, ":p"))
  t.eq(result, expected)
  t.eq(err, nil)
  t.eq(calls.cmd[1], "/env/pico8")
  t.eq(calls.cmd[2], "-run")
  t.eq(calls.cmd[3], expected)
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end)

t.test("run_cart reports missing carts and launch failures", function()
  local pico = require("picolsp")
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local file = dir .. "/plain.lua"
  write_file(file, "x=1\n")
  local buf = edit_file(file)
  local called = false
  local result, err = with_run_state({}, function()
    called = true
    return 1
  end, function()
    return pico.run_cart({ save = false })
  end)
  t.eq(result, nil)
  t.match(err, "no %.p8 cart found")
  t.eq(called, false)
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  local cart = dir .. "/main.p8"
  write_file(cart, "cart\n")
  local cart_buf = edit_file(cart)
  local failed, fail_err = with_run_state({ pico8_cmd = "/missing/pico8" }, function()
    return -1
  end, function()
    return pico.run_cart({ save = false })
  end)
  t.eq(failed, nil)
  t.contains(fail_err, "could not launch PICO-8")
  pcall(vim.api.nvim_buf_delete, cart_buf, { force = true })
end)
