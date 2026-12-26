-- Verified release download/extraction for the Neovim plugin.
local config = require("picolsp.config")
local sha256_lua = require("picolsp.sha256")

local M = {}

M.RELEASES_URL = "https://github.com/asimmons91/picolsp/releases/download"
M.RELEASES_API_URL = "https://api.github.com/repos/asimmons91/picolsp/releases?per_page=100"
M.RELEASES_MAX_PAGES = 5
M.METADATA_TTL_SECONDS = 24 * 60 * 60

M.SYSTEM_TIMEOUT_MS = 15000
M.HTTP_TIMEOUT_MS = 120000
M.EXTRACT_TIMEOUT_MS = 120000
local LOCK_TIMEOUT_MS = 60000
-- Longer than the worst-case HTTP/extract operation (2*HTTP + extract time)
-- so a live install cannot be mistaken for a stale lock.
local LOCK_STALE_SECONDS = 900

local function default_deps()
  local uv = vim.uv or vim.loop
  return {
    stdpath_data = function()
      return vim.fn.stdpath("data")
    end,
    is_windows = function()
      return vim.fn.has("win32") == 1
    end,
    goos = function()
      local sys = uv.os_uname().sysname:lower()
      if sys == "linux" then
        return "linux"
      elseif sys == "darwin" then
        return "darwin"
      elseif sys:match("windows") or sys:match("mingw") or sys:match("msys") then
        return "windows"
      end
      return nil
    end,
    goarch = function()
      local machine = uv.os_uname().machine:lower()
      if machine == "x86_64" or machine == "amd64" then
        return "amd64"
      elseif machine == "aarch64" or machine == "arm64" or machine == "arm" then
        return "arm64"
      end
      return nil
    end,
    executable = function(path)
      if path == "/bin/sh" then
        return uv.fs_stat(path) ~= nil
      end
      return vim.fn.executable(path) == 1
    end,
    system = function(cmd)
      return vim.system(cmd, { timeout = M.SYSTEM_TIMEOUT_MS }):wait(M.SYSTEM_TIMEOUT_MS)
    end,
    now = function()
      return os.time()
    end,
    defer = function(fn)
      vim.schedule(fn)
    end,
    http_get = function(url, dest)
      local result = vim.system({
        "curl",
        "--fail",
        "--location",
        "--silent",
        "--show-error",
        "--output",
        dest,
        url,
      }, { timeout = M.HTTP_TIMEOUT_MS }):wait(M.HTTP_TIMEOUT_MS)
      if result.code ~= 0 then
        if result.code == 124 then
          return nil, string.format("curl timed out for %s after %dms", url, M.HTTP_TIMEOUT_MS)
        end
        local detail = result.stderr and result.stderr ~= "" and (": " .. result.stderr) or ""
        return nil, string.format("curl failed for %s (exit %s)%s", url, tostring(result.code), detail)
      end
      return true
    end,
    exists = function(path)
      return uv.fs_stat(path) ~= nil
    end,
    is_dir = function(path)
      local st = uv.fs_stat(path)
      return st ~= nil and st.type == "directory"
    end,
    mkdir = function(path)
      local ok = vim.fn.mkdir(path, "p")
      if ok == 0 and not uv.fs_stat(path) then
        return nil, "could not create directory " .. path
      end
      return true
    end,
    read_file = function(path)
      local f, err = io.open(path, "rb")
      if not f then
        return nil, err or ("cannot read " .. path)
      end
      local data = f:read("*a")
      f:close()
      return data
    end,
    write_file = function(path, data)
      local f, err = io.open(path, "wb")
      if not f then
        return nil, err or ("cannot write " .. path)
      end
      f:write(data)
      f:close()
      return true
    end,
    sha256 = function(data)
      local ok, digest = pcall(vim.fn.sha256, data)
      if ok and type(digest) == "string" and #digest == 64 then
        return digest:lower()
      end
      -- Neovim 0.11 raises for strings containing NUL bytes.
      return sha256_lua.hex(data)
    end,
    chmod = function(path, mode)
      local ok, err = uv.fs_chmod(path, mode)
      if not ok then
        return nil, err or ("could not chmod " .. path)
      end
      return true
    end,
    rename = function(from, to)
      local ok, err = uv.fs_rename(from, to)
      if not ok then
        return nil, err or string.format("could not rename %s to %s", from, to)
      end
      return true
    end,
    remove = function(path)
      vim.fn.delete(path, "rf")
      return true
    end,
    list_dir = function(path)
      local fd = uv.fs_scandir(path)
      local names = {}
      if not fd then
        return names
      end
      while true do
        local name = uv.fs_scandir_next(fd)
        if not name then
          break
        end
        names[#names + 1] = name
      end
      return names
    end,
    extract = function(archive, dest, goos, ext)
      local cmd
      if ext == ".zip" then
        cmd = { "unzip", "-q", archive, "-d", dest }
      else
        cmd = { "tar", "-xzf", archive, "-C", dest }
      end
      local result = vim.system(cmd, { timeout = M.EXTRACT_TIMEOUT_MS }):wait(M.EXTRACT_TIMEOUT_MS)
      if result.code ~= 0 then
        if result.code == 124 then
          return nil, string.format("archive extraction timed out after %dms", M.EXTRACT_TIMEOUT_MS)
        end
        local detail = result.stderr and result.stderr ~= "" and (": " .. result.stderr) or ""
        return nil, string.format("archive extraction failed (exit %s)%s", tostring(result.code), detail)
      end
      return true
    end,
  }
end

M.default_deps = default_deps

local RESERVED_VERSION_NAMES = {
  con = true,
  prn = true,
  aux = true,
  nul = true,
  com1 = true,
  com2 = true,
  com3 = true,
  com4 = true,
  com5 = true,
  com6 = true,
  com7 = true,
  com8 = true,
  com9 = true,
  lpt1 = true,
  lpt2 = true,
  lpt3 = true,
  lpt4 = true,
  lpt5 = true,
  lpt6 = true,
  lpt7 = true,
  lpt8 = true,
  lpt9 = true,
}

local function valid_version_identifiers(text)
  if text == "" or text:find("..", 1, true) then
    return false
  end
  local start = 1
  while true do
    local dot = text:find(".", start, true)
    local part = dot and text:sub(start, dot - 1) or text:sub(start)
    if part == "" or not part:match("^[%w%-]+$") then
      return false
    end
    if not dot then
      return true
    end
    start = dot + 1
  end
end

local function valid_server_version(version)
  if type(version) ~= "string" or version == "" or #version > 128 then
    return false
  end
  if
    version == "."
    or version == ".."
    or version:find("..", 1, true)
    or version:find("[/\\:]")
    or version:find("%s")
  then
    return false
  end
  local lower = version:lower()
  if RESERVED_VERSION_NAMES[lower] then
    return false
  end
  local core, suffix = version:match("^(%d+%.%d+%.%d+)(.*)$")
  if not core then
    return false
  end
  if suffix == "" then
    return true
  end
  if suffix:sub(1, 1) == "-" then
    local rest = suffix:sub(2)
    local plus = rest:find("+", 1, true)
    if plus then
      local pre = rest:sub(1, plus - 1)
      local build = rest:sub(plus + 1)
      return valid_version_identifiers(pre) and valid_version_identifiers(build)
    end
    return valid_version_identifiers(rest)
  end
  if suffix:sub(1, 1) == "+" then
    return valid_version_identifiers(suffix:sub(2))
  end
  return false
end

--- Return a cache-safe version validation error (or nil).
function M.validate_version(version)
  if type(version) ~= "string" or version == "" then
    return "server version must be a non-empty string"
  end
  if not valid_server_version(version) then
    return "invalid server version for cache path: " .. tostring(version)
  end
  return nil
end

function M.release_base_url(version)
  return string.format("%s/v%s/", M.RELEASES_URL, version)
end

--- Map (version, goos, goarch) to the release asset name and extension.
function M.asset_name(version, goos, goarch)
  local err = M.validate_version(version)
  if err then
    return nil, nil, err
  end
  local valid_goos = { linux = true, darwin = true, windows = true }
  if not valid_goos[goos] then
    return nil, nil, "unsupported OS for PicoLSP release download: " .. tostring(goos)
  end
  if goarch ~= "amd64" and goarch ~= "arm64" then
    return nil, nil, "unsupported architecture for PicoLSP release download: " .. tostring(goarch)
  end
  local ext = goos == "windows" and ".zip" or ".tar.gz"
  local name = string.format("picolsp_%s_%s_%s%s", version, goos, goarch, ext)
  return name, ext, nil
end

function M.cache_root(deps)
  deps = deps or default_deps()
  local data = deps.stdpath_data()
  if not data or data == "" then
    error("vim.fn.stdpath('data') returned an empty path")
  end
  return data .. "/picolsp"
end

function M.cache_path(version, deps)
  deps = deps or default_deps()
  local exe = deps.is_windows() and "picolsp.exe" or "picolsp"
  return M.cache_root(deps) .. "/" .. version .. "/" .. exe
end

--- Return the highest compatible verified version already present in cache.
function M.latest_cached_version(deps)
  deps = deps or default_deps()
  local root = M.cache_root(deps)
  local names = deps.list_dir(root)
  local best = nil
  for _, name in ipairs(names) do
    if config.server_version_eligible(name) and deps.is_dir(root .. "/" .. name) then
      local target = M.cache_path(name, deps)
      if deps.exists(target) and deps.executable(target) then
        if best == nil or (config.compare_versions(name, best) or 0) > 0 then
          best = name
        end
      end
    end
  end
  return best
end

--- Parse checksums.txt into filename -> lowercase sha256 map.
function M.parse_checksums(text)
  local out = {}
  if type(text) ~= "string" then
    return out
  end
  for line in text:gmatch("[^\r\n]+") do
    local hash, name = line:match("^(%x+)[ \t]+(.+)$")
    if hash and #hash == 64 then
      name = name:gsub("^%s+", ""):gsub("%s+$", "")
      if name ~= "" then
        out[name] = hash:lower()
      end
    end
  end
  return out
end

local function id_suffix()
  local uv = vim.uv or vim.loop
  local now = uv.hrtime and uv.hrtime() or os.time()
  return string.format("%d-%d-%d", vim.fn.getpid(), os.time(), now % 1000000)
end

local function lock_token()
  local uv = vim.uv or vim.loop
  local now = uv.hrtime and uv.hrtime() or os.time()
  return string.format("%d-%d-%.0f", vim.fn.getpid(), os.time(), now % 1000000000000)
end

local function read_lock_owner(lock)
  local f = io.open(lock .. "/owner", "r")
  if not f then
    return nil
  end
  local data = f:read("*a")
  f:close()
  if type(data) ~= "string" then
    return nil
  end
  return data:match("^%s*(.-)%s*$")
end

local function write_lock_owner(lock, token)
  local f, err = io.open(lock .. "/owner", "w")
  if not f then
    return nil, err
  end
  f:write(token)
  f:close()
  return true
end

local function remove_quarantined_lock(quarantine, lock, expected_owner)
  local uv = vim.uv or vim.loop
  if read_lock_owner(quarantine) ~= expected_owner then
    -- A fresh lock was moved between the stale check and rename; restore it
    -- when the lock path is still free.
    if not uv.fs_stat(lock) then
      pcall(uv.fs_rename, quarantine, lock)
    end
    return false
  end
  if expected_owner ~= nil then
    local ok = uv.fs_unlink(quarantine .. "/owner")
    if not ok then
      if not uv.fs_stat(lock) then
        pcall(uv.fs_rename, quarantine, lock)
      end
      return false
    end
  end
  local ok = uv.fs_rmdir(quarantine)
  if ok then
    return true
  end
  if not uv.fs_stat(quarantine) then
    return true
  end
  -- Once the expected owner was removed, never restore the malformed
  -- directory to the lock path; retry recursive cleanup in quarantine.
  pcall(vim.fn.delete, quarantine, "rf")
  if not uv.fs_stat(quarantine) then
    return true
  end
  return false
end

local function acquire_lock(root)
  local uv = vim.uv or vim.loop
  local lock = root .. "/.picolsp-install.lock"
  local token = lock_token()
  local start = uv.now()
  while true do
    local ok = uv.fs_mkdir(lock, 448) -- 0700
    if ok then
      local wrote, werr = write_lock_owner(lock, token)
      if not wrote then
        pcall(uv.fs_rmdir, lock)
        return nil, nil, "failed to initialize PicoLSP cache lock: " .. tostring(werr)
      end
      return lock, token, nil
    end
    if uv.now() - start >= LOCK_TIMEOUT_MS then
      return nil, nil, "timed out waiting for PicoLSP cache lock"
    end
    local st = uv.fs_stat(lock)
    if
      st
      and st.type == "directory"
      and st.mtime
      and st.mtime.sec
      and (os.time() - st.mtime.sec) > LOCK_STALE_SECONDS
    then
      -- Re-check ownership and age, then atomically rename the stale lock to
      -- a unique quarantine path before verifying/deleting its owner file.
      local owner = read_lock_owner(lock)
      local st2 = uv.fs_stat(lock)
      local still_stale = st2
        and st2.type == "directory"
        and st2.mtime
        and st2.mtime.sec
        and (os.time() - st2.mtime.sec) > LOCK_STALE_SECONDS
        and read_lock_owner(lock) == owner
      if still_stale then
        local quarantine = lock .. ".stale-" .. lock_token()
        if uv.fs_rename(lock, quarantine) then
          if not remove_quarantined_lock(quarantine, lock, owner) then
            vim.wait(25)
          end
        else
          vim.wait(25)
        end
      else
        vim.wait(25)
      end
    else
      vim.wait(25)
    end
  end
end

local function release_lock(lock, token)
  if read_lock_owner(lock) ~= token then
    return
  end
  local uv = vim.uv or vim.loop
  local quarantine = lock .. ".release-" .. lock_token()
  if not uv.fs_rename(lock, quarantine) then
    return
  end
  remove_quarantined_lock(quarantine, lock, token)
end

local function fail_cleanup(deps, tmpdir, message)
  if tmpdir then
    pcall(deps.remove, tmpdir)
  end
  return nil, message
end

local function non_negative_int_text(text)
  return text == "0" or text:match("^[1-9]%d*$") ~= nil
end

--- Parse a stable release tag `vMAJOR.MINOR.PATCH` to its version string.
-- Prerelease/build/non-SemVer tags return nil.
function M.parse_release_tag(tag)
  if type(tag) ~= "string" then
    return nil
  end
  local major, minor, patch = tag:match("^v(%d+)%.(%d+)%.(%d+)$")
  if not major or not non_negative_int_text(major) or not non_negative_int_text(minor) or not non_negative_int_text(patch) then
    return nil
  end
  return major .. "." .. minor .. "." .. patch
end

local function normalize_releases(raw)
  if type(raw) ~= "table" then
    return nil
  end
  local out = {}
  for _, release in ipairs(raw) do
    if type(release) == "table" and type(release.tag_name) == "string" then
      local assets = {}
      local assets_present
      if type(release.assets_present) == "boolean" then
        assets_present = release.assets_present
      else
        assets_present = type(release.assets) == "table"
      end
      if type(release.assets) == "table" then
        for _, asset in ipairs(release.assets) do
          if type(asset) == "string" then
            assets[#assets + 1] = asset
          elseif type(asset) == "table" and type(asset.name) == "string" then
            assets[#assets + 1] = asset.name
          end
        end
      end
      out[#out + 1] = {
        tag_name = release.tag_name,
        draft = release.draft == true,
        prerelease = release.prerelease == true,
        assets = assets,
        assets_present = assets_present,
      }
    end
  end
  return out
end

function M.metadata_cache_path(deps)
  deps = deps or default_deps()
  return M.cache_root(deps) .. "/.release-metadata-" .. config.COMPATIBLE_SERVER_SERIES .. ".json"
end

local function read_metadata_cache(path, deps)
  local data = deps.read_file(path)
  if not data then
    return nil
  end
  local ok, decoded = pcall(vim.json.decode, data)
  if
    not ok
    or type(decoded) ~= "table"
    or type(decoded.checked_at) ~= "number"
    or decoded.series ~= config.COMPATIBLE_SERVER_SERIES
  then
    return nil
  end
  local releases = normalize_releases(decoded.releases)
  if not releases then
    return nil
  end
  return { checked_at = decoded.checked_at, releases = releases }
end

--- Discover server release metadata from GitHub Releases API or a fresh cache.
-- Returns releases, err. On API failure an older valid cache is returned as a
-- stale fallback along with the error for logging.
function M.discover_releases(deps)
  deps = deps or default_deps()
  local cache_path = M.metadata_cache_path(deps)
  local cached = read_metadata_cache(cache_path, deps)
  local now = deps.now and deps.now() or os.time()
  if cached and cached.checked_at <= now and (now - cached.checked_at) <= M.METADATA_TTL_SECONDS then
    return cached.releases, nil
  end
  local root = M.cache_root(deps)
  local ok, merr = deps.mkdir(root)
  if not ok then
    if cached then
      return cached.releases, merr
    end
    return nil, merr
  end
  local releases = {}
  local page = 1
  while page <= M.RELEASES_MAX_PAGES do
    local url = M.RELEASES_API_URL
    if page > 1 then
      url = url .. "&page=" .. page
    end
    local tmp = root .. "/.releases-" .. id_suffix() .. ".json"
    local dlok, dlerr = deps.http_get(url, tmp)
    if not dlok then
      pcall(deps.remove, tmp)
      if cached then
        return cached.releases, dlerr or "failed to fetch release metadata"
      end
      return nil, dlerr or "failed to fetch release metadata"
    end
    local text, rerr = deps.read_file(tmp)
    pcall(deps.remove, tmp)
    if not text then
      if cached then
        return cached.releases, rerr or "failed to read release metadata"
      end
      return nil, rerr or "failed to read release metadata"
    end
    local decode_ok, decoded = pcall(vim.json.decode, text)
    local page_releases = decode_ok and normalize_releases(decoded) or nil
    if not page_releases then
      local parse_err = "invalid GitHub Releases API response"
      if cached then
        return cached.releases, parse_err
      end
      return nil, parse_err
    end
    for _, release in ipairs(page_releases) do
      releases[#releases + 1] = release
    end
    if #page_releases < 100 then
      break
    end
    page = page + 1
  end
  local entry = {
    checked_at = now,
    series = config.COMPATIBLE_SERVER_SERIES,
    releases = releases,
  }
  local write_ok, werr = deps.write_file(cache_path, vim.json.encode(entry))
  if not write_ok then
    -- Discovery still succeeded; cache failure is not fatal.
    return releases, werr
  end
  return releases, nil
end

--- Return eligible stable patches in numeric descending order.
function M.latest_candidates(deps)
  deps = deps or default_deps()
  local releases, derr = M.discover_releases(deps)
  if not releases then
    return {}, derr
  end
  local goos = deps.goos()
  local goarch = deps.goarch()
  local seen = {}
  local candidates = {}
  for _, release in ipairs(releases) do
    if not release.draft and not release.prerelease then
      local version = M.parse_release_tag(release.tag_name)
      if version and config.server_version_eligible(version) and not seen[version] then
        local eligible = true
        if release.assets_present then
          local asset = M.asset_name(version, goos, goarch)
          local has_asset = false
          local has_checksums = false
          for _, name in ipairs(release.assets) do
            if name == "checksums.txt" then
              has_checksums = true
            elseif asset and name == asset then
              has_asset = true
            end
          end
          eligible = asset ~= nil and has_checksums and has_asset
        end
        if eligible then
          seen[version] = true
          candidates[#candidates + 1] = version
        end
      end
    end
  end
  table.sort(candidates, function(a, b)
    return config.compare_versions(a, b) > 0
  end)
  return candidates, derr
end

--- Resolve configured server_version (`latest-patch` or exact SemVer).
function M.resolve_version(opts, deps)
  opts = opts or config.resolve({})
  deps = deps or default_deps()
  local requested = opts.server_version or config.LATEST_PATCH_VERSION
  if requested == config.LATEST_PATCH_VERSION then
    local candidates, derr = M.latest_candidates(deps)
    if #candidates > 0 then
      return candidates[1], nil
    end
    if derr then
      return nil, derr
    end
    return config.PINNED_SERVER_VERSION, nil
  end
  local verr = M.validate_version(requested)
  if verr then
    return nil, verr
  end
  return requested, nil
end

local function skippable_candidate_error(err)
  return type(err) == "string" and err:find("checksums.txt has no entry", 1, true) ~= nil
end

--- Resolve and ensure the latest compatible patch (latest-patch mode).
-- Returns path, err, source, version.
function M.resolve_latest(opts, deps)
  opts = opts or config.resolve({})
  deps = deps or default_deps()
  local cached_latest = M.latest_cached_version(deps)
  if cached_latest then
    return M.cache_path(cached_latest, deps), nil, "cache", cached_latest
  end
  local candidates, discovery_err = M.latest_candidates(deps)
  local last_err = discovery_err
  for _, version in ipairs(candidates) do
    local cached = M.cache_path(version, deps)
    if deps.exists(cached) and deps.executable(cached) then
      return cached, nil, "cache", version
    end
    if opts.auto_download then
      local copy = vim.deepcopy(opts)
      copy.server_version = version
      local path, err = M.ensure(copy, deps)
      if path then
        return path, nil, "download", version
      end
      last_err = err
      if not skippable_candidate_error(err) then
        break
      end
    else
      last_err = "server binary not found (wanted version " .. version .. ")"
    end
  end
  local baseline = config.PINNED_SERVER_VERSION
  local cached_baseline = M.cache_path(baseline, deps)
  if deps.exists(cached_baseline) and deps.executable(cached_baseline) then
    return cached_baseline, nil, "cache", baseline
  end
  if opts.auto_download then
    local copy = vim.deepcopy(opts)
    copy.server_version = baseline
    local path, err = M.ensure(copy, deps)
    if path then
      return path, nil, "download", baseline
    end
    if err then
      last_err = err
    end
  end
  return nil,
    last_err or ("could not resolve a compatible PicoLSP server in series " .. config.COMPATIBLE_SERVER_SERIES),
    "missing",
    nil
end

--- Check/download a newer compatible patch for background startup updates.
-- Returns path, err, version. Existing cached versions are returned as-is.
function M.check_latest_patch(opts, deps)
  opts = opts or config.resolve({})
  deps = deps or default_deps()
  local candidates, discovery_err = M.latest_candidates(deps)
  local last_err = discovery_err
  for _, version in ipairs(candidates) do
    local cached = M.cache_path(version, deps)
    if deps.exists(cached) and deps.executable(cached) then
      return cached, nil, version
    end
    local copy = vim.deepcopy(opts)
    copy.server_version = version
    local path, err = M.ensure(copy, deps)
    if path then
      return path, nil, version
    end
    last_err = err
    if not skippable_candidate_error(err) then
      return nil, err, version
    end
  end
  return nil, last_err or "no eligible server release found", nil
end

local function validate_extracted_binary(extracted_bin, version, deps)
  local result = deps.system({ extracted_bin, "version", "--json" })
  if not result or result.code ~= 0 then
    return nil, "could not verify extracted PicoLSP server version"
  end
  local ok, decoded = pcall(vim.json.decode, result.stdout or "")
  if not ok or type(decoded) ~= "table" then
    return nil, "extracted PicoLSP server returned invalid version JSON"
  end
  if
    decoded.schemaVersion ~= 1
    or decoded.serverVersion ~= version
    or decoded.pico8Version ~= config.TARGET_PICO8_VERSION
  then
    return nil,
      string.format(
        "extracted PicoLSP server version mismatch: expected %s (target PICO-8 %s), got %s (schema %s, PICO-8 %s)",
        version,
        config.TARGET_PICO8_VERSION,
        tostring(decoded.serverVersion),
        tostring(decoded.schemaVersion),
        tostring(decoded.pico8Version)
      )
  end
  if
    type(decoded.budgetProtocolVersions) ~= "table"
    or config.highest_common_version(config.SUPPORTED_BUDGET_PROTOCOL_VERSIONS, decoded.budgetProtocolVersions) == nil
  then
    return nil, "extracted PicoLSP server has no compatible budget protocol version"
  end
  return true
end

local function prune_cache(root, active_version, deps)
  local names = deps.list_dir(root)
  local versions = {}
  for _, name in ipairs(names) do
    if M.validate_version(name) == nil and deps.is_dir(root .. "/" .. name) then
      versions[#versions + 1] = name
    end
  end
  local keep = {
    [active_version] = true,
    [config.PINNED_SERVER_VERSION] = true,
  }
  local previous = nil
  for _, name in ipairs(versions) do
    if not keep[name] then
      local cmp = config.compare_versions(name, active_version)
      if
        cmp
        and cmp < 0
        and config.version_series(name) == config.COMPATIBLE_SERVER_SERIES
        and config.version_at_least(name, config.MIN_SERVER_VERSION) == true
      then
        if previous == nil or (config.compare_versions(name, previous) or 0) > 0 then
          previous = name
        end
      end
    end
  end
  if previous then
    keep[previous] = true
  end
  for _, name in ipairs(versions) do
    if not keep[name] then
      pcall(deps.remove, root .. "/" .. name)
    end
  end
end

local function install_locked(version, goos, asset, ext, root, deps)
  local tmpdir = root .. "/.tmp-" .. version .. "-" .. id_suffix()
  local ok, merr = deps.mkdir(tmpdir)
  if not ok then
    return nil, merr
  end

  local checksums_path = tmpdir .. "/checksums.txt"
  local url = M.release_base_url(version)
  local dlok, dlerr = deps.http_get(url .. "checksums.txt", checksums_path)
  if not dlok then
    return fail_cleanup(deps, tmpdir, dlerr or "failed to download checksums.txt")
  end
  local checksums_text, rerr = deps.read_file(checksums_path)
  if not checksums_text then
    return fail_cleanup(deps, tmpdir, rerr or "failed to read checksums.txt")
  end
  local checksums = M.parse_checksums(checksums_text)
  local expected = checksums[asset]
  if not expected then
    return fail_cleanup(deps, tmpdir, string.format("checksums.txt has no entry for %s; refusing to install", asset))
  end

  local archive_path = tmpdir .. "/" .. asset
  dlok, dlerr = deps.http_get(url .. asset, archive_path)
  if not dlok then
    return fail_cleanup(deps, tmpdir, dlerr or ("failed to download " .. asset))
  end
  local archive_data, aerr = deps.read_file(archive_path)
  if not archive_data then
    return fail_cleanup(deps, tmpdir, aerr or ("failed to read " .. archive_path))
  end
  local actual = deps.sha256(archive_data):lower()
  if actual ~= expected then
    return fail_cleanup(
      deps,
      tmpdir,
      string.format("SHA-256 mismatch for %s: expected %s, got %s", asset, expected, actual)
    )
  end

  local extract_dir = tmpdir .. "/extract"
  ok, merr = deps.mkdir(extract_dir)
  if not ok then
    return fail_cleanup(deps, tmpdir, merr)
  end
  local exok, exerr = deps.extract(archive_path, extract_dir, goos, ext)
  if not exok then
    return fail_cleanup(deps, tmpdir, exerr or "archive extraction failed")
  end
  local exe_name = goos == "windows" and "picolsp.exe" or "picolsp"
  local extracted_bin = extract_dir .. "/" .. exe_name
  if not deps.exists(extracted_bin) then
    return fail_cleanup(deps, tmpdir, string.format("archive %s does not contain %s at its root", asset, exe_name))
  end
  if checksums[exe_name] then
    local bin_data, berr = deps.read_file(extracted_bin)
    if not bin_data then
      return fail_cleanup(deps, tmpdir, berr or ("failed to read extracted " .. exe_name))
    end
    local bin_hash = deps.sha256(bin_data):lower()
    if bin_hash ~= checksums[exe_name] then
      return fail_cleanup(
        deps,
        tmpdir,
        string.format(
          "SHA-256 mismatch for extracted %s: expected %s, got %s",
          exe_name,
          checksums[exe_name],
          bin_hash
        )
      )
    end
  end
  if goos ~= "windows" then
    local cok, cerr = deps.chmod(extracted_bin, 493) -- 0755
    if not cok then
      return fail_cleanup(deps, tmpdir, cerr)
    end
  end
  local vok, verr = validate_extracted_binary(extracted_bin, version, deps)
  if not vok then
    return fail_cleanup(deps, tmpdir, verr)
  end

  local target = M.cache_path(version, deps)
  local target_dir = vim.fs.dirname(target)
  ok, merr = deps.mkdir(target_dir)
  if not ok then
    return fail_cleanup(deps, tmpdir, merr)
  end
  local staging = target_dir .. "/.picolsp.tmp-" .. id_suffix()
  local rok, rerr2 = deps.rename(extracted_bin, staging)
  if not rok then
    return fail_cleanup(deps, tmpdir, rerr2)
  end
  local backup = target .. ".old"
  local had_old = deps.exists(target)
  if had_old then
    if deps.exists(backup) then
      pcall(deps.remove, backup)
    end
    local bok, berr = deps.rename(target, backup)
    if not bok then
      pcall(deps.remove, staging)
      return fail_cleanup(deps, tmpdir, berr)
    end
  end
  local iok, ierr = deps.rename(staging, target)
  if not iok then
    if had_old then
      pcall(deps.rename, backup, target)
    end
    pcall(deps.remove, staging)
    return fail_cleanup(deps, tmpdir, ierr)
  end
  if had_old then
    pcall(deps.remove, backup)
  end
  pcall(deps.remove, tmpdir)
  prune_cache(root, version, deps)
  return target
end

--- Install the configured release version, replacing only on full success.
function M.install(opts, deps)
  deps = deps or default_deps()
  opts = opts or config.resolve({})
  local version = opts.server_version or config.LATEST_PATCH_VERSION
  if version == config.LATEST_PATCH_VERSION then
    local resolved, rerr = M.resolve_version(opts, deps)
    if not resolved then
      return nil, rerr
    end
    version = resolved
  end
  local verr = M.validate_version(version)
  if verr then
    return nil, verr
  end
  local goos = deps.goos()
  local goarch = deps.goarch()
  local asset, ext, aerr = M.asset_name(version, goos, goarch)
  if aerr then
    return nil, aerr
  end
  if not deps.executable("curl") then
    return nil, "PicoLSP download requires curl on PATH"
  end
  local extractor = ext == ".zip" and "unzip" or "tar"
  if not deps.executable(extractor) then
    return nil, string.format("PicoLSP download requires %s on PATH", extractor)
  end

  local root = M.cache_root(deps)
  local ok, merr = deps.mkdir(root)
  if not ok then
    return nil, merr
  end
  local lock, token, lerr = acquire_lock(root)
  if not lock then
    return nil, lerr
  end
  local pcall_ok, result, install_err = xpcall(function()
    return install_locked(version, goos, asset, ext, root, deps)
  end, debug.traceback)
  release_lock(lock, token)
  if not pcall_ok then
    return nil, tostring(result)
  end
  return result, install_err
end

--- Ensure the configured cached version exists, downloading only if missing.
function M.ensure(opts, deps)
  deps = deps or default_deps()
  opts = opts or config.resolve({})
  if (opts.server_version or config.LATEST_PATCH_VERSION) == config.LATEST_PATCH_VERSION then
    local candidates, discovery_err = M.latest_candidates(deps)
    local last_err = discovery_err
    for _, version in ipairs(candidates) do
      local copy = vim.deepcopy(opts)
      copy.server_version = version
      local path, err = M.ensure(copy, deps)
      if path then
        return path, nil, version
      end
      last_err = err
      if not skippable_candidate_error(err) then
        break
      end
    end
    local baseline = config.PINNED_SERVER_VERSION
    local copy = vim.deepcopy(opts)
    copy.server_version = baseline
    local path, err = M.ensure(copy, deps)
    if path then
      return path, nil, baseline
    end
    return nil, err or last_err or ("could not resolve a compatible PicoLSP server in series " .. config.COMPATIBLE_SERVER_SERIES)
  end
  local version, rerr = M.resolve_version(opts, deps)
  if not version then
    return nil, rerr
  end
  opts = vim.deepcopy(opts)
  opts.server_version = version
  local verr = M.validate_version(version)
  if verr then
    return nil, verr
  end
  local target = M.cache_path(version, deps)
  if not opts.force and deps.exists(target) and deps.executable(target) then
    return target
  end
  return M.install(opts, deps)
end

--- Explicitly re-download and swap the configured version.
function M.update(opts, deps)
  deps = deps or default_deps()
  local copy = vim.deepcopy(opts or config.resolve({}))
  if (copy.server_version or config.LATEST_PATCH_VERSION) == config.LATEST_PATCH_VERSION then
    local candidates, discovery_err = M.latest_candidates(deps)
    local last_err = discovery_err
    for _, version in ipairs(candidates) do
      local attempt = vim.deepcopy(copy)
      attempt.server_version = version
      attempt.force = true
      local path, err = M.install(attempt, deps)
      if path then
        return path, nil, version
      end
      last_err = err
      if not skippable_candidate_error(err) then
        return nil, err, version
      end
    end
    return nil, last_err or "no eligible server release found", nil
  end
  local version, rerr = M.resolve_version(copy, deps)
  if not version then
    return nil, rerr, nil
  end
  copy.server_version = version
  copy.force = true
  local path, err = M.install(copy, deps)
  return path, err, version
end

return M
