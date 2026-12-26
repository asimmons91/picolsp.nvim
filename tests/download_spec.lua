local t = require("tests.harness")
local config = require("picolsp.config")
local binary = require("picolsp.binary")
local download = require("picolsp.download")

local function write_file(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read("*a")
  f:close()
  return data
end

local function sha256(data)
  return require("picolsp.sha256").hex(data)
end

local function make_tar_gz(dir, archive, files)
  local stage = dir .. "/stage"
  vim.fn.mkdir(stage, "p")
  local args = { "tar", "-czf", archive, "-C", stage }
  for name, data in pairs(files) do
    write_file(stage .. "/" .. name, data)
    args[#args + 1] = name
  end
  local res = vim.system(args):wait()
  assert(res.code == 0, res.stderr or "tar failed")
end

local function make_zip(dir, archive, files)
  local stage = dir .. "/zipstage"
  vim.fn.mkdir(stage, "p")
  local args = { "zip", "-q", archive }
  for name, data in pairs(files) do
    write_file(stage .. "/" .. name, data)
    args[#args + 1] = name
  end
  local res = vim.system(args, { cwd = stage }):wait()
  assert(res.code == 0, res.stderr or "zip failed")
end

t.test("asset naming, cache paths, and checksum parsing", function()
  t.eq(download.asset_name("0.6.0", "linux", "amd64"), "picolsp_0.6.0_linux_amd64.tar.gz")
  local name, ext = download.asset_name("0.6.0", "darwin", "arm64")
  t.eq(name, "picolsp_0.6.0_darwin_arm64.tar.gz")
  t.eq(ext, ".tar.gz")
  local wname, wext = download.asset_name("0.6.0", "windows", "amd64")
  t.eq(wname, "picolsp_0.6.0_windows_amd64.zip")
  t.eq(wext, ".zip")
  t.ok(download.asset_name("0.6.0", "freebsd", "amd64") == nil)
  t.ok(download.asset_name("0.6.0", "linux", "386") == nil)
  t.ok(download.asset_name("../evil", "linux", "amd64") == nil)
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return "/data"
  end
  deps.is_windows = function()
    return false
  end
  t.eq(download.cache_path("0.6.0", deps), "/data/picolsp/0.6.0/picolsp")
  deps.is_windows = function()
    return true
  end
  t.eq(download.cache_path("0.6.0", deps), "/data/picolsp/0.6.0/picolsp.exe")
  local hash = string.rep("a", 64)
  local parsed = download.parse_checksums(hash .. "  asset.tar.gz\n" .. string.rep("B", 64) .. " checksums.txt\r\nbad line\n")
  t.eq(parsed["asset.tar.gz"], hash)
  t.eq(parsed["checksums.txt"], string.rep("b", 64))
  t.eq(parsed["bad"], nil)
end)

t.test("download rejects unsafe server version paths", function()
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return "/data"
  end
  deps.is_windows = function()
    return false
  end
  for _, bad_version in ipairs({
    ".",
    "..",
    "../escape",
    "0.6.0/other",
    "0.6.0\\other",
    "CON",
    "0.6.0..1",
    "0.6.0-.",
    "0.6.0-rc..1",
    "0.4",
  }) do
    local verr = download.validate_version(bad_version)
    t.ok(verr ~= nil, "expected invalid version: " .. bad_version)
    t.match(verr, "invalid server version", "version validation message: " .. bad_version)
  end
  t.eq(download.validate_version("0.6.0"), nil)
  t.eq(download.validate_version("1.2.3-rc.1+build.5"), nil)
  local bad = { server_version = "../escape", auto_download = true }
  local path, err = download.ensure(bad, deps)
  t.eq(path, nil)
  t.match(err, "invalid server version", "unsafe ensure version")
  local bpath, berr, bsource = binary.resolve(bad, deps)
  t.eq(bpath, nil)
  t.match(berr, "invalid server version", "unsafe resolve version")
  t.eq(bsource, "cache")
  local dot = { server_version = ".", auto_download = true }
  local dpath, derr = download.ensure(dot, deps)
  t.eq(dpath, nil)
  t.match(derr, "invalid server version", "dot version rejected")
end)

t.test("binary resolution order and version info", function()
  local calls = {}
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return "/data"
  end
  deps.is_windows = function()
    return false
  end
  deps.exepath = function(name)
    calls.path_name = name
    return calls.on_path
  end
  deps.executable = function(path)
    return calls.exec_ok and calls.exec_ok[path] == true or false
  end
  deps.exists = function(path)
    return calls.exists_ok and calls.exists_ok[path] == true or false
  end
  calls.on_path = "/usr/bin/picolsp"
  calls.exec_ok = { ["/custom/picolsp"] = true, ["/usr/bin/picolsp"] = true, ["/data/picolsp/0.6.0/picolsp"] = true }
  local opts = config.resolve({ cmd = "/custom/picolsp" })
  local path, err, source = binary.resolve(opts, deps)
  t.eq(path, "/custom/picolsp")
  t.eq(err, nil)
  t.eq(source, "cmd")
  -- Non-executable cmd override is an error, not fallback.
  local bad_cmd = config.resolve({ cmd = "/missing/picolsp" })
  path, err, source = binary.resolve(bad_cmd, deps)
  t.eq(path, nil)
  t.match(err, "not executable", "bad cmd error")
  -- PATH next.
  opts = config.resolve({})
  path, err, source = binary.resolve(opts, deps)
  t.eq(path, "/usr/bin/picolsp")
  t.eq(source, "path")
  -- Cache next (exact pin).
  calls.on_path = nil
  calls.exists_ok = { ["/data/picolsp/0.6.0/picolsp"] = true }
  path, err, source = binary.resolve(config.resolve({ server_version = "0.6.0" }), deps)
  t.eq(path, "/data/picolsp/0.6.0/picolsp")
  t.eq(source, "cache")
  -- Missing with auto_download disabled yields install instructions.
  calls.exists_ok = {}
  path, err, source = binary.resolve(config.resolve({ auto_download = false }), deps)
  t.eq(path, nil)
  t.match(err, "auto_download = true", "missing binary error")
  -- Default auto_download invokes downloader.ensure when cache misses (exact pin).
  local downloader = require("picolsp.download")
  local old_ensure = downloader.ensure
  downloader.ensure = function(o, d)
    calls.ensure_called = true
    return "/downloaded/picolsp"
  end
  local p = { binary.resolve(config.resolve({ server_version = "0.6.0" }), deps) }
  downloader.ensure = old_ensure
  t.eq(p[1], "/downloaded/picolsp")
  t.eq(p[2], nil)
  t.eq(p[3], "download")
  t.eq(p[4], "0.6.0")
  t.eq(calls.ensure_called, true)

  -- version_info parsing.
  deps.system = function(cmd)
    calls.version_cmd = cmd
    return {
      code = 0,
      stdout = '{"schemaVersion":1,"serverVersion":"0.6.0","pico8Version":"0.2.7","budgetProtocolVersions":[1]}',
    }
  end
  deps.executable = function()
    return true
  end
  local info = binary.version_info("/bin/picolsp", deps)
  t.eq(info.serverVersion, "0.6.0")
  t.eq(info.pico8Version, "0.2.7")
  t.eq(info.budgetProtocolVersions[1], 1)
  t.eq(calls.version_cmd[2], "version")
  t.eq(calls.version_cmd[3], "--json")
  deps.system = function()
    return { code = 1, stderr = "boom" }
  end
  local bad_info, verr = binary.version_info("/bin/picolsp", deps)
  t.eq(bad_info, nil)
  t.match(verr, "could not read PicoLSP server version", "version error")
  deps.system = function()
    return { code = 0, stdout = "not-json" }
  end
  local bad_json, jerr = binary.version_info("/bin/picolsp", deps)
  t.eq(bad_json, nil)
  t.match(jerr, "not valid JSON", "version json error")
end)

t.test("log header and server command construction", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local log_path = tmp .. "/nested/picolsp.log"
  local deps = download.default_deps()
  local ok, err = binary.append_log_header(log_path, config.resolve({}), deps)
  t.eq(ok, true, tostring(err))
  local data = read_file(log_path)
  t.match(data, "PicoLSP Neovim plugin 0%.6%.0", "header plugin version")
  t.match(data, "PICO%-8 0%.2%.7", "header pico8 version")
  -- Append second session header.
  binary.append_log_header(log_path, config.resolve({}), deps)
  local data2 = read_file(log_path)
  t.ok(#data2 > #data)
  deps.is_windows = function()
    return false
  end
  deps.executable = function(p)
    return p == "/bin/sh" or p == "sh"
  end
  local cmd = binary.server_command("/bin/picolsp", config.resolve({ server_log_level = "debug" }), log_path, deps)
  t.eq(cmd[1], "/bin/sh")
  local joined = table.concat(cmd, " ")
  t.contains(joined, "--stdio")
  t.contains(joined, "--log-level debug")
  t.contains(joined, "--log-file " .. log_path)
  t.contains(joined, "2>>", "stderr redirect")
  deps.is_windows = function()
    return true
  end
  local win_cmd = binary.server_command("C:/picolsp.exe", config.resolve({}), log_path, deps)
  t.eq(win_cmd[1], "C:/picolsp.exe")
  t.eq(win_cmd[2], "--stdio")
  t.contains(table.concat(win_cmd, " "), "--log-file " .. log_path)
  local direct_deps = download.default_deps()
  direct_deps.is_windows = function()
    return false
  end
  direct_deps.executable = function()
    return false
  end
  local direct = binary.server_command("/bin/picolsp", config.resolve({}), log_path, direct_deps)
  t.eq(direct[1], "/bin/picolsp")
end)

t.test("download install success, checksums, swap, and cleanup", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local data_dir = tmp .. "/data"
  vim.fn.mkdir(data_dir, "p")
  local fixture = tmp .. "/fixture"
  vim.fn.mkdir(fixture, "p")
  local archive = fixture .. "/picolsp_0.6.0_linux_amd64.tar.gz"
  local binary_data = "fake-picolsp-binary-v1"
  make_tar_gz(fixture, archive, { picolsp = binary_data, LICENSE = "MIT" })
  local archive_bytes = assert(read_file(archive))
  local archive_hash = sha256(archive_bytes)
  local binary_hash = sha256(binary_data)
  local checksums = string.format(
    "%s  picolsp_0.6.0_linux_amd64.tar.gz\n%s  picolsp\n",
    archive_hash,
    binary_hash
  )
  write_file(fixture .. "/checksums.txt", checksums)
  local files = {
    ["checksums.txt"] = fixture .. "/checksums.txt",
    ["picolsp_0.6.0_linux_amd64.tar.gz"] = archive,
  }
  local urls = {}
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return data_dir
  end
  deps.goos = function()
    return "linux"
  end
  deps.goarch = function()
    return "amd64"
  end
  deps.is_windows = function()
    return false
  end
  deps.http_get = function(url, dest)
    urls[#urls + 1] = url
    local name = url:match("/([^/]+)$")
    local src = files[name]
    if not src then
      return nil, "unexpected URL " .. url
    end
    write_file(dest, assert(read_file(src)))
    return true
  end
  deps.system = function()
    return {
      code = 0,
      stdout = '{"schemaVersion":1,"serverVersion":"0.6.0","pico8Version":"0.2.7","budgetProtocolVersions":[1]}',
    }
  end
  -- Older series cache and foreign .tmp-* dirs must not be kept unless active/
  -- baseline/previous same-series.
  local old_dir = data_dir .. "/picolsp/0.3.0"
  vim.fn.mkdir(old_dir, "p")
  write_file(old_dir .. "/picolsp", "old-version")
  local foreign_tmp = data_dir .. "/picolsp/.tmp-other-process-1"
  vim.fn.mkdir(foreign_tmp, "p")
  write_file(foreign_tmp .. "/foreign", "keep")
  local target, err = download.ensure(config.resolve({ server_version = "0.6.0" }), deps)
  t.eq(err, nil, tostring(err))
  t.eq(target, data_dir .. "/picolsp/0.6.0/picolsp")
  t.eq(read_file(target), binary_data)
  t.eq(read_file(old_dir .. "/picolsp"), nil, "older series cache pruned")
  t.eq(read_file(foreign_tmp .. "/foreign"), "keep", "foreign temp dir preserved")
  t.eq(urls[1], "https://github.com/asimmons91/picolsp/releases/download/v0.6.0/checksums.txt")
  t.eq(urls[2], "https://github.com/asimmons91/picolsp/releases/download/v0.6.0/picolsp_0.6.0_linux_amd64.tar.gz")
  t.ok(vim.fn.executable(target) == 1, "installed binary executable")
  -- Own temp dirs and lock dir are cleaned.
  local names = download.default_deps().list_dir(data_dir .. "/picolsp")
  local listed = {}
  for _, name in ipairs(names) do
    listed[name] = true
  end
  t.ok(listed["0.6.0"], "installed version present")
  t.eq(listed["0.3.0"], nil, "older series cache pruned")
  t.ok(listed[".tmp-other-process-1"], "foreign temp dir preserved")
  t.eq(listed[".picolsp-install.lock"], nil, "lock dir released")
  for _, name in ipairs(names) do
    t.eq(name:match("^%.tmp%-0%.5%.0%-"), nil, "own temp dir cleaned: " .. name)
  end

  -- Update swaps to v2 on success.
  local binary_v2 = "fake-picolsp-binary-v2"
  local archive_v2 = fixture .. "/v2.tar.gz"
  make_tar_gz(fixture, archive_v2, { picolsp = binary_v2 })
  local archive_v2_hash = sha256(assert(read_file(archive_v2)))
  write_file(fixture .. "/checksums_v2.txt", string.format("%s  picolsp_0.6.0_linux_amd64.tar.gz\n", archive_v2_hash))
  local old_files = files
  files = {
    ["checksums.txt"] = fixture .. "/checksums_v2.txt",
    ["picolsp_0.6.0_linux_amd64.tar.gz"] = archive_v2,
  }
  local updated, uerr = download.update(config.resolve({ server_version = "0.6.0" }), deps)
  t.eq(uerr, nil, tostring(uerr))
  t.eq(updated, target)
  t.eq(read_file(target), binary_v2)

  -- Failure during update leaves previous binary intact and cleans temp files.
  deps.http_get = function(url, dest)
    local name = url:match("/([^/]+)$")
    if name == "checksums.txt" then
      write_file(dest, old_files["checksums.txt"] and read_file(old_files["checksums.txt"]) or "")
      return true
    end
    return nil, "network down (partial)"
  end
  files = old_files
  local _, ferr = download.update(config.resolve({ server_version = "0.6.0" }), deps)
  t.ok(ferr ~= nil)
  t.match(ferr, "network down", "update failure")
  t.eq(read_file(target), binary_v2, "old binary preserved after failed update")
  local after_names = download.default_deps().list_dir(data_dir .. "/picolsp")
  for _, name in ipairs(after_names) do
    t.eq(name:match("^%.tmp%-0%.5%.0%-"), nil, "own temp cleaned after failure: " .. name)
    t.eq(name:match("^%.picolsp"), nil, "lock/staging cleaned after failure: " .. name)
  end
  t.eq(read_file(old_dir .. "/picolsp"), nil, "older series cache not restored after failure")
  t.eq(read_file(foreign_tmp .. "/foreign"), "keep", "foreign temp kept after failure")

  -- Checksum mismatch fails closed and preserves previous binary.
  local wrong_checksums = string.rep("0", 64) .. "  picolsp_0.6.0_linux_amd64.tar.gz\n"
  write_file(fixture .. "/checksums_bad.txt", wrong_checksums)
  files = {
    ["checksums.txt"] = fixture .. "/checksums_bad.txt",
    ["picolsp_0.6.0_linux_amd64.tar.gz"] = archive,
  }
  deps.http_get = function(url, dest)
    local name = url:match("/([^/]+)$")
    local src = files[name]
    if not src then
      return nil, "unexpected url"
    end
    write_file(dest, assert(read_file(src)))
    return true
  end
  local _, cerr = download.update(config.resolve({ server_version = "0.6.0" }), deps)
  t.ok(cerr ~= nil)
  t.match(cerr, "SHA%-256 mismatch", "checksum mismatch error")
  t.eq(read_file(target), binary_v2, "old binary preserved after checksum mismatch")

  -- Missing checksum entry fails closed.
  write_file(fixture .. "/checksums_missing.txt", string.rep("a", 64) .. "  other.tar.gz\n")
  files["checksums.txt"] = fixture .. "/checksums_missing.txt"
  local _, merr = download.update(config.resolve({ server_version = "0.6.0" }), deps)
  t.ok(merr ~= nil)
  t.match(merr, "no entry for picolsp_0.6.0_linux_amd64.tar.gz", "missing checksum error")
  t.eq(read_file(target), binary_v2)

  -- Binary checksum line mismatch fails when published.
  write_file(
    fixture .. "/checksums_binbad.txt",
    string.format("%s  picolsp_0.6.0_linux_amd64.tar.gz\n%s  picolsp\n", archive_hash, string.rep("f", 64))
  )
  files = {
    ["checksums.txt"] = fixture .. "/checksums_binbad.txt",
    ["picolsp_0.6.0_linux_amd64.tar.gz"] = archive,
  }
  local _, berr = download.update(config.resolve({ server_version = "0.6.0" }), deps)
  t.ok(berr ~= nil)
  t.match(berr, "SHA%-256 mismatch for extracted picolsp", "binary checksum mismatch")
  t.eq(read_file(target), binary_v2)
end)

t.test("download windows zip extraction mapping", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local data_dir = tmp .. "/data"
  vim.fn.mkdir(data_dir, "p")
  local fixture = tmp .. "/fixture"
  vim.fn.mkdir(fixture, "p")
  local archive = fixture .. "/picolsp_0.6.0_windows_amd64.zip"
  local exe_data = "fake-picolsp-exe"
  if vim.fn.executable("zip") == 1 then
    make_zip(fixture, archive, { ["picolsp.exe"] = exe_data })
  else
    write_file(archive, "not a real zip")
  end
  local archive_hash = sha256(assert(read_file(archive)))
  write_file(
    fixture .. "/checksums.txt",
    string.format("%s  picolsp_0.6.0_windows_amd64.zip\n", archive_hash)
  )
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return data_dir
  end
  deps.goos = function()
    return "windows"
  end
  deps.goarch = function()
    return "amd64"
  end
  deps.is_windows = function()
    return true
  end
  local extracted_with = nil
  deps.extract = function(arc, dest, goos, ext)
    extracted_with = { arc = arc, goos = goos, ext = ext }
    vim.fn.mkdir(dest, "p")
    write_file(dest .. "/picolsp.exe", exe_data)
    return true
  end
  deps.http_get = function(url, dest)
    local name = url:match("/([^/]+)$")
    local src = name == "checksums.txt" and (fixture .. "/checksums.txt") or archive
    write_file(dest, assert(read_file(src)))
    return true
  end
  deps.system = function()
    return {
      code = 0,
      stdout = '{"schemaVersion":1,"serverVersion":"0.6.0","pico8Version":"0.2.7","budgetProtocolVersions":[1]}',
    }
  end
  local target, err = download.ensure(config.resolve({ server_version = "0.6.0" }), deps)
  t.eq(err, nil, tostring(err))
  t.eq(target, data_dir .. "/picolsp/0.6.0/picolsp.exe")
  t.eq(read_file(target), exe_data)
  t.eq(extracted_with.goos, "windows")
  t.eq(extracted_with.ext, ".zip")
end)

t.test("download requires curl and extractor", function()
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return vim.fn.tempname()
  end
  deps.goos = function()
    return "linux"
  end
  deps.goarch = function()
    return "amd64"
  end
  deps.is_windows = function()
    return false
  end
  deps.executable = function()
    return false
  end
  local _, err = download.install(config.resolve({ server_version = "0.6.0" }), deps)
  t.match(err, "requires curl", "missing curl error")
  deps.executable = function(name)
    return name == "curl"
  end
  local _, err2 = download.install(config.resolve({ server_version = "0.6.0" }), deps)
  t.match(err2, "requires tar", "missing tar error")
end)

t.test("default process helpers use timeouts and report curl timeout", function()
  local old_system = vim.system
  local seen = {}
  local next_result = { code = 0, stdout = "", stderr = "" }
  vim.system = function(cmd, opts)
    seen[#seen + 1] = { cmd = cmd, opts = opts }
    return {
      wait = function(_self, timeout)
        seen[#seen].wait_timeout = timeout
        return next_result
      end,
    }
  end
  local ok, err = pcall(function()
    local deps = download.default_deps()
    deps.system({ "picolsp", "version", "--json" })
    deps.http_get("https://example.test/checksums.txt", "/tmp/checksums.txt")
    deps.extract("/tmp/archive.tar.gz", "/tmp/extract", "linux", ".tar.gz")
  end)
  vim.system = old_system
  if not ok then
    error(err)
  end
  t.eq(#seen, 3)
  for _, call in ipairs(seen) do
    t.ok(call.opts and call.opts.timeout and call.opts.timeout > 0, "system timeout option")
    t.ok(call.wait_timeout and call.wait_timeout > 0, "wait timeout argument")
  end
  -- Curl timeout code 124 reports a clean error instead of hanging.
  vim.system = function()
    return {
      wait = function()
        return { code = 124, stderr = "" }
      end,
    }
  end
  local deps = download.default_deps()
  local hok, herr = deps.http_get("https://example.test/a", "/tmp/a")
  vim.system = old_system
  t.eq(hok, nil)
  t.match(herr, "timed out")
end)

t.test("explicit update path failure, success, and cmd override refusal", function()
  local pico = require("picolsp")
  local downloader = require("picolsp.download")
  local old_update = downloader.update
  local old_notify = vim.notify
  local notes = {}
  vim.notify = function(msg, level)
    notes[#notes + 1] = { msg = tostring(msg), level = level }
  end
  local prev_binary = pico._state.binary
  local prev_override = pico._state.binary_override
  local prev_opts = pico._state.opts
  pico._state.opts = config.resolve({ server_version = "0.6.0" })
  pico._state.binary = "/old/picolsp"
  pico._state.binary_override = nil
  downloader.update = function()
    return nil, "offline"
  end
  local path, err = pico.update_server()
  t.eq(path, nil)
  t.match(err, "offline", "update failure error")
  t.eq(pico._state.binary, "/old/picolsp", "failed update keeps previous binary")
  t.eq(notes[#notes].level, vim.log.levels.ERROR)
  downloader.update = function()
    return "/cache/picolsp"
  end
  path, err = pico.update_server()
  t.eq(err, nil, tostring(err))
  t.eq(path, "/cache/picolsp")
  t.eq(pico._state.binary, "/cache/picolsp")
  t.eq(pico._state.binary_override, "/cache/picolsp", "updated binary remains authoritative for restarted clients")
  pico._state.opts = config.resolve({ cmd = "/custom/picolsp" })
  local refused, rerr = pico.update_server()
  t.eq(refused, nil)
  t.match(rerr, "cmd override", "update refusal")
  downloader.update = old_update
  vim.notify = old_notify
  pico._state.binary = prev_binary
  pico._state.binary_override = prev_override
  pico._state.opts = prev_opts
end)

local function api_release(version, overrides)
  local release = {
    tag_name = "v" .. version,
    draft = false,
    prerelease = false,
    assets = {
      { name = "checksums.txt" },
      { name = download.asset_name(version, "linux", "amd64") },
    },
  }
  for k, v in pairs(overrides or {}) do
    release[k] = v
  end
  return release
end

local function phase13_deps(tmp)
  local deps = download.default_deps()
  deps.stdpath_data = function()
    return tmp
  end
  deps.goos = function()
    return "linux"
  end
  deps.goarch = function()
    return "amd64"
  end
  deps.is_windows = function()
    return false
  end
  return deps
end

t.test("phase 13 release discovery, filtering, cache, and stale fallback", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local deps = phase13_deps(tmp)
  local now = 1000
  deps.now = function()
    return now
  end
  local http_calls = 0
  local fail_http = false
  local malformed = false
  local releases = {
    api_release("0.6.0"),
    api_release("0.6.1"),
    api_release("0.6.2"),
    api_release("0.6.10"),
    api_release("0.6.11", {
      assets = { { name = "checksums.txt" } },
    }),
    api_release("0.6.3-rc.1", { prerelease = true }),
    api_release("0.6.4", { draft = true }),
    api_release("0.7.0"),
    api_release("1.0.0"),
    api_release("0.5.99"),
    { tag_name = "not-semver" },
    api_release("0.6.1"),
  }
  deps.http_get = function(url, dest)
    t.eq(url, download.RELEASES_API_URL)
    http_calls = http_calls + 1
    if fail_http then
      return nil, "offline"
    end
    if malformed then
      write_file(dest, "not-json")
    else
      write_file(dest, vim.json.encode(releases))
    end
    return true
  end
  local candidates, err = download.latest_candidates(deps)
  t.eq(err, nil, tostring(err))
  t.eq(table.concat(candidates, ","), "0.6.10,0.6.2,0.6.1,0.6.0")
  t.eq(http_calls, 1, "first discovery fetches API once")
  -- Fresh cache avoids the network inside the TTL.
  now = 1000 + download.METADATA_TTL_SECONDS
  candidates, err = download.latest_candidates(deps)
  t.eq(err, nil, tostring(err))
  t.eq(http_calls, 1, "fresh metadata cache avoids API")
  t.eq(candidates[1], "0.6.10")
  -- Stale cache falls back on API failure.
  now = 1000 + download.METADATA_TTL_SECONDS + 1
  fail_http = true
  candidates, err = download.latest_candidates(deps)
  t.ok(err ~= nil, "stale fallback reports discovery error")
  t.eq(candidates[1], "0.6.10", "stale cache still supplies candidates")
  -- Without any cache, failures yield no candidates/error.
  pcall(deps.remove, download.metadata_cache_path(deps))
  fail_http = false
  malformed = true
  local empty, merr = download.latest_candidates(deps)
  t.eq(#empty, 0)
  t.ok(merr ~= nil, "malformed API response fails discovery")
  t.eq(download.resolve_version(config.resolve({}), deps), nil)
  t.eq(select(2, download.resolve_version(config.resolve({}), deps)) ~= nil, true)
  t.eq(download.resolve_version(config.resolve({ server_version = "0.6.0" }), deps), "0.6.0")
end)

t.test("phase 13 latest-patch cache resolution and opt-out", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local deps = phase13_deps(tmp)
  deps.exepath = function()
    return nil
  end
  local function cache_fake(version)
    local dir = tmp .. "/picolsp/" .. version
    vim.fn.mkdir(dir, "p")
    local path = dir .. "/picolsp"
    write_file(path, "#!/bin/sh\nexit 0\n")
    vim.uv.fs_chmod(path, 493)
  end
  cache_fake("0.6.0")
  cache_fake("0.6.1")
  cache_fake("0.3.0")
  deps.http_get = function()
    error("cached resolution must not hit the network")
  end
  local path, err, source, version = binary.resolve(config.resolve({}), deps)
  t.eq(err, nil, tostring(err))
  t.eq(path, tmp .. "/picolsp/0.6.1/picolsp")
  t.eq(source, "cache")
  t.eq(version, "0.6.1")
  -- Opt-out uses the pinned baseline from cache, not the latest cached patch.
  local p2, e2, s2, v2 = binary.resolve(config.resolve({ auto_download = false }), deps)
  t.eq(e2, nil, tostring(e2))
  t.eq(p2, tmp .. "/picolsp/0.6.0/picolsp")
  t.eq(s2, "cache")
  t.eq(v2, "0.6.0")
  -- Exact pin uses only the exact cached version.
  local p3, e3, s3, v3 = binary.resolve(config.resolve({ server_version = "0.6.0" }), deps)
  t.eq(e3, nil, tostring(e3))
  t.eq(p3, tmp .. "/picolsp/0.6.0/picolsp")
  t.eq(s3, "cache")
  t.eq(v3, "0.6.0")
end)

t.test("phase 13 latest update skips incomplete candidates and verifies version JSON", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local fixture = tmp .. "/fixture"
  vim.fn.mkdir(fixture, "p")
  local data_dir = tmp .. "/data"
  vim.fn.mkdir(data_dir, "p")
  local binary_061 = "fake-picolsp-binary-0.6.1"
  local archive_061 = fixture .. "/picolsp_0.6.1_linux_amd64.tar.gz"
  make_tar_gz(fixture, archive_061, { picolsp = binary_061 })
  local hash_061 = sha256(assert(read_file(archive_061)))
  write_file(
    fixture .. "/checksums_061.txt",
    string.format("%s  picolsp_0.6.1_linux_amd64.tar.gz\n", hash_061)
  )
  local archive_062 = fixture .. "/picolsp_0.6.2_linux_amd64.tar.gz"
  make_tar_gz(fixture, archive_062, { picolsp = "fake-0.6.2" })
  local hash_062 = sha256(assert(read_file(archive_062)))
  -- 0.6.2 checksums lacks the archive entry, so update must skip it.
  write_file(fixture .. "/checksums_062.txt", string.format("%s  other.tar.gz\n", hash_062))
  local deps = phase13_deps(data_dir)
  deps.now = function()
    return 2000
  end
  deps.http_get = function(url, dest)
    if url == download.RELEASES_API_URL then
      write_file(dest, vim.json.encode({
        api_release("0.6.0"),
        api_release("0.6.1"),
        api_release("0.6.2"),
      }))
      return true
    end
    local version = url:match("/v([%d%.]+)/")
    local name = url:match("/([^/]+)$")
    local src
    if name == "checksums.txt" then
      src = version == "0.6.2" and fixture .. "/checksums_062.txt" or fixture .. "/checksums_061.txt"
    elseif version == "0.6.2" then
      src = archive_062
    else
      src = archive_061
    end
    if not src then
      return nil, "unexpected url " .. url
    end
    write_file(dest, assert(read_file(src)))
    return true
  end
  deps.system = function(cmd)
    local stdout = '{"schemaVersion":1,"serverVersion":"0.6.1","pico8Version":"0.2.7","budgetProtocolVersions":[1]}'
    return { code = 0, stdout = stdout }
  end
  local path, err, version = download.update(config.resolve({}), deps)
  t.eq(err, nil, tostring(err))
  t.eq(version, "0.6.1")
  t.eq(path, data_dir .. "/picolsp/0.6.1/picolsp")
  t.eq(read_file(path), binary_061)
  t.eq(read_file(data_dir .. "/picolsp/0.6.2/picolsp"), nil)

  -- Version JSON mismatch fails closed and preserves the previous binary.
  local bad_archive = fixture .. "/bad.tar.gz"
  local bad_binary = "bad-binary"
  make_tar_gz(fixture, bad_archive, { picolsp = bad_binary })
  local bad_hash = sha256(assert(read_file(bad_archive)))
  write_file(fixture .. "/checksums_bad.txt", string.format("%s  picolsp_0.6.1_linux_amd64.tar.gz\n", bad_hash))
  local old_http_get = deps.http_get
  deps.http_get = function(url, dest)
    if url == download.RELEASES_API_URL then
      write_file(dest, vim.json.encode({ api_release("0.6.1") }))
      return true
    end
    local name = url:match("/([^/]+)$")
    local src = name == "checksums.txt" and fixture .. "/checksums_bad.txt" or bad_archive
    write_file(dest, assert(read_file(src)))
    return true
  end
  deps.system = function()
    return {
      code = 0,
      stdout = '{"schemaVersion":1,"serverVersion":"0.7.0","pico8Version":"0.2.7","budgetProtocolVersions":[1]}',
    }
  end
  local bad_path, bad_err = download.update(config.resolve({ server_version = "0.6.1" }), deps)
  t.eq(bad_path, nil)
  t.match(bad_err, "version mismatch")
  t.eq(read_file(data_dir .. "/picolsp/0.6.1/picolsp"), binary_061, "previous verified binary preserved")
  deps.http_get = old_http_get
end)

t.test("phase 13 cache retention keeps active, baseline, and one previous patch", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local fixture = tmp .. "/fixture"
  vim.fn.mkdir(fixture, "p")
  local data_dir = tmp .. "/data"
  vim.fn.mkdir(data_dir, "p")
  local deps = phase13_deps(data_dir)
  local function cache_dir(version)
    local dir = data_dir .. "/picolsp/" .. version
    vim.fn.mkdir(dir, "p")
    write_file(dir .. "/picolsp", "#!/bin/sh\nexit 0\n")
    vim.uv.fs_chmod(dir .. "/picolsp", 493)
  end
  cache_dir("0.6.0")
  cache_dir("0.6.1")
  cache_dir("0.3.0")
  local archive = fixture .. "/picolsp_0.6.2_linux_amd64.tar.gz"
  local data = "fake-0.6.2"
  make_tar_gz(fixture, archive, { picolsp = data })
  local hash = sha256(assert(read_file(archive)))
  write_file(fixture .. "/checksums.txt", string.format("%s  picolsp_0.6.2_linux_amd64.tar.gz\n", hash))
  deps.http_get = function(url, dest)
    local name = url:match("/([^/]+)$")
    write_file(dest, assert(read_file(name == "checksums.txt" and fixture .. "/checksums.txt" or archive)))
    return true
  end
  deps.system = function()
    return {
      code = 0,
      stdout = '{"schemaVersion":1,"serverVersion":"0.6.2","pico8Version":"0.2.7","budgetProtocolVersions":[1]}',
    }
  end
  local target, err = download.ensure(config.resolve({ server_version = "0.6.2" }), deps)
  t.eq(err, nil, tostring(err))
  t.eq(target, data_dir .. "/picolsp/0.6.2/picolsp")
  t.ok(download.default_deps().exists(data_dir .. "/picolsp/0.6.1/picolsp"), "previous patch retained")
  t.ok(download.default_deps().exists(data_dir .. "/picolsp/0.6.0/picolsp"), "baseline retained")
  t.eq(download.default_deps().exists(data_dir .. "/picolsp/0.3.0/picolsp"), false, "older series pruned")
end)

t.test("phase 13 discovery paginates within bounded page budget", function()
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local deps = phase13_deps(tmp)
  deps.now = function()
    return 3000
  end
  local calls = {}
  local pages = {
    [1] = {},
    [2] = { api_release("0.6.2") },
  }
  for i = 1, 100 do
    pages[1][i] = { tag_name = "malformed-" .. i }
  end
  deps.http_get = function(url, dest)
    local page = tonumber(url:match("&page=(%d+)$")) or 1
    calls[#calls + 1] = page
    write_file(dest, vim.json.encode(pages[page] or {}))
    return true
  end
  local candidates, err = download.latest_candidates(deps)
  t.eq(err, nil, tostring(err))
  t.eq(table.concat(calls, ","), "1,2")
  t.eq(candidates[1], "0.6.2")
end)
