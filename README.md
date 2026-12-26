# PicoLSP for Neovim

A thin Neovim 0.11+ plugin for the PicoLSP language server. It uses Neovim's
built-in `vim.lsp.config()` / `vim.lsp.enable()` and has no dependency on
`nvim-lspconfig`, Mason, or a statusline plugin.

## Requirements

- Neovim **0.11+**
- A PicoLSP server binary (`picolsp`) on `PATH`, configured with `cmd`, or
  downloaded from a verified GitHub Release (enabled by default)
- For verified downloads: `curl` and `tar` (Linux/Darwin) or `unzip` (Windows)

The plugin version is `0.5.1` and requires PicoLSP server `0.5.0` or newer
(older servers still enable standard LSP features with custom budget features
disabled).

## Installation

This repository is the standalone Neovim plugin for
[PicoLSP](https://github.com/asimmons91/picolsp). The language server remains
in the PicoLSP repository; the plugin can find an existing server binary or
download and checksum-verify the pinned server release automatically.

### lazy.nvim (recommended)

Add this to your lazy.nvim configuration (for example
`~/.config/nvim/lua/plugins/picolsp.lua`):

```lua
return {
  'asimmons91/picolsp.nvim',
  main = 'picolsp',
  ft = { 'pico8', 'pico8-lua' },
  opts = {
    -- auto_download = true,     -- default: fetch verified server if missing
    -- cmd = '/absolute/path/to/picolsp', -- use a local server instead
    -- pico8_cmd = '/path/to/pico8',       -- PICO-8 executable for run_cart()
    -- server_version = '0.5.0',  -- pinned release version
    -- lua_attachment = 'auto',   -- auto | always | never
    -- format_on_save = true,     -- format attached buffers before write
    -- fix_on_save = true,        -- apply safe lint auto-fixes before formatting
    -- smart_enter = true,        -- smart Enter/indent for PICO-8 buffers
    -- native_completion = false, -- opt-in built-in completion + p8-* trigger (bare Neovim; keep off with LazyVim/blink/nvim-cmp)
    settings = {
      -- Mirrors the server's picolsp settings section; .picolsp.json remains
      -- the repo-shared configuration.
      -- budget = { warningThreshold = 90 },
      -- lint = { preset = 'recommended' },
    },
  },
}
```

- `main = 'picolsp'` selects the plugin module.
- `ft = { 'pico8', 'pico8-lua' }` lazy-loads setup, filetype detection, and
  the LSP client when a PICO-8 file or workspace PICO-8 Lua file opens.
  `ftdetect/picolsp.lua` registers both filetypes; add `cmd` triggers (for
  example `cmd = { 'PicoLSPInfo', 'PicoLSPUpdate' }`) or use `lazy = false`
  if you want commands available before opening a PICO-8 file.
- `opts` is passed to `require('picolsp').setup(opts)` automatically.
- By default `auto_download = true`: when no local/cached server is found,
  the plugin downloads and SHA-256 verifies the pinned server release from
  `asimmons91/picolsp`. Set `auto_download = false` to disable network
  downloads and require `picolsp` on `PATH`, `cmd`, or the cache.
- `:PicoLSPUpdate` explicitly re-downloads the configured server version.
  `opts.cmd` is never overwritten.

### Manual runtimepath install

```sh
git clone https://github.com/asimmons91/picolsp.nvim \
  ~/.local/share/nvim/site/pack/plugins/start/picolsp.nvim
```

Then call `setup()` in your Neovim configuration:

```lua
require('picolsp').setup({
  -- auto_download = true by default
  settings = {
    -- budget = { warningThreshold = 90 },
  },
})
```

`plugin/picolsp.lua` is only a load guard; `ftdetect/picolsp.lua` registers
filetype detection and `setup()` registers commands and enables the LSP
client.

### Filetypes and LuaLS coexistence

- `.p8` buffers use filetype `pico8`.
- With the default `lua_attachment = "auto"`, `.lua` buffers inside a `.p8`
  workspace (a `.p8` cart in the same directory or an ancestor) are detected
  as `pico8-lua`. PicoLSP attaches to them; plain `lua` servers such as
  `lua_ls` (including LazyVim's default `lua_ls` setup) do not attach there.
- `.lua` files outside a PICO-8 workspace stay filetype `lua` and are left to
  `lua_ls`/other Lua tooling. Plain `lua` buffers in a project context
  (`.picolsp.json` or `.p8` marker) are also attached by `"auto"` as a
  fallback and remain visible to `lua_ls`.
- Included `.lua` files are still analyzed in parent cart context even when
  detected as `pico8-lua`; `.lua` files not included by a cart use standalone
  mode. Opening a plain `lua` buffer never opts it into standalone mode; use
  `:PicoLSPEnableLua` or `files.standaloneLuaGlobs` for standalone units.
- `lua_attachment = "never"` keeps `.lua` as plain `lua`, disables automatic
  `.lua` detection/attachment, and only attaches `pico8`/`pico8-lua` (use
  `:PicoLSPEnableLua` or an explicit filetype rule to opt in).
- `lua_attachment = "always"` keeps `.lua` as plain `lua` and attaches
  PicoLSP to all `lua` buffers (the server remains inert outside PICO-8
  contexts). Use it only if you do not also need `lua_ls` on those buffers.

## LazyVim and lazy.nvim

PicoLSP uses Neovim 0.11's built-in LSP APIs, so LazyVim's `nvim-lspconfig`
setup and default LSP keymaps work without changes. Install it from its
standalone repository with a regular lazy.nvim spec.

Add `~/.config/nvim/lua/plugins/picolsp.lua`:

```lua
return {
  {
    'asimmons91/picolsp.nvim',
    main = 'picolsp',
    ft = { 'pico8', 'pico8-lua' },
    opts = {
      -- auto_download = true, -- default: verified GitHub Release download
      -- cmd = vim.fn.expand('~/.local/bin/picolsp'),
      settings = {
        budget = { warningThreshold = 85 },
        formatter = { columnWidth = 80, quoteStyle = 'autoPreferDouble' },
      },
    },
    keys = {
      { '<leader>cpb', '<cmd>PicoLSPBudget<cr>', desc = 'PICO-8 budget breakdown' },
      { '<leader>cpi', '<cmd>PicoLSPInfo<cr>', desc = 'PICO-8 server info' },
      { '<leader>cpl', '<cmd>PicoLSPLog<cr>', desc = 'PICO-8 server log' },
      { '<leader>cpr', '<cmd>PicoLSPRestart<cr>', desc = 'PICO-8 restart server' },
      { '<leader>cpf', '<cmd>lua vim.lsp.buf.format({ async = false })<cr>', desc = 'PICO-8 format buffer' },
      { '<leader>cpR', function() require('picolsp').run_cart() end, desc = 'PICO-8 run workspace cart' },
    },
  },
}
```

- `opts` is passed to `require('picolsp').setup(opts)`; `main = 'picolsp'`
  explicitly selects the module.
- `ft` lazy-loads the plugin on PICO-8 buffers. `ftdetect/picolsp.lua`
  registers `pico8` (`.p8`) and `pico8-lua` (workspace `.lua` files), so both
  filetypes are needed. Use `lazy = false` or `cmd` triggers if you want
  setup and commands available before opening a PICO-8 file.
- Mason does not package `picolsp`; the plugin's default `auto_download = true`
  fetches the pinned verified server release when no local binary is found.
  Set `cmd` or put `picolsp` on `PATH` to use a local server, or set
  `auto_download = false` to disable downloads.
- LazyVim's default LSP mappings (`K`, `gd`, `<leader>ca`, `<leader>cr`, ...)
  attach through its normal `LspAttach` hook; no PicoLSP-specific LSP setup is
  needed. The keys above avoid LazyVim defaults.
- P8SCII `p8-*` glyph completion works through LazyVim's existing
  blink.cmp/nvim-cmp LSP source with the default `native_completion = false`.
  Keep that option off on LazyVim; use `<C-Space>` if a glyph suggestion does
  not open immediately after typing `p8-`. See
  [P8SCII glyph completion](#p8scii-glyph-completion).
- LazyVim's `lua_ls` only runs on plain `lua` buffers. In PICO-8 projects
  with a `.p8` cart, `.lua` files are `pico8-lua`, so `lua_ls` stays out of
  the way without disabling LazyVim's Lua LSP; outside PICO-8 projects `.lua`
  remains `lua`. Included `.lua` files keep parent-cart analysis. For a
  Lua-only PICO-8 project with `.picolsp.json` and no `.p8` cart, plain `lua`
  stays `lua`; configure `lua_ls` globals or add a `pico8-lua` filetype rule
  for those files.

LazyVim lualine component:

```lua
return {
  'nvim-lualine/lualine.nvim',
  opts = function(_, opts)
    table.insert(opts.sections.lualine_x, {
      function() return require('picolsp').statusline() end,
      cond = function() return require('picolsp').statusline() ~= '' end,
      color = function()
        local hl = require('picolsp').statusline_highlight()
        local resolved = vim.api.nvim_get_hl(0, { name = hl, link = false })
        return { fg = resolved.fg and string.format('#%06x', resolved.fg) or nil }
      end,
    })
  end,
}
```

Run `:checkhealth picolsp` to verify filetype registration, LSP config/enabled
state, binary resolution, and active clients when tuning a LazyVim setup.
`:checkhealth` reports an uncached binary without starting a network download.

## Binary resolution

1. `opts.cmd` explicit server binary path.
2. `picolsp` executable on `PATH` (covers Mason or system installs).
3. Cached `stdpath('data')/picolsp/0.5.0/picolsp[.exe]`.
4. If `auto_download = true` (default), download and verify the
   pinned/configured version from GitHub Releases (see below); if disabled,
   show an error with install instructions. Discovery/download failure never
   prevents Neovim from starting.

### Download contract and security

Downloads use HTTPS from
`https://github.com/asimmons91/picolsp/releases/download/v0.5.0/`:

- `picolsp_0.5.0_<goos>_<goarch>.tar.gz` on Linux/Darwin, `.zip` on
  Windows (`goos` = `linux|darwin|windows`, `goarch` = `amd64|arm64`).
- `checksums.txt` lists `<64-hex-sha256>  <asset-filename>` lines.
- The archive SHA-256 is verified with `vim.fn.sha256` against `checksums.txt`
  before extraction. Missing checksum entries or mismatches fail closed and
  delete temporary files.
- The archive is extracted into a temporary directory under the cache with
  `tar`/`unzip`; the extracted `picolsp[.exe]` is optionally checked against a
  published binary checksum line, marked executable, and atomically swapped
  into `<cache>/0.5.0/picolsp[.exe]`. A failed check or extraction leaves
  any previous binary intact.
- Other cached versions and unrelated temporary directories are left intact;
  only this install's temporary download/extract directory and lock are cleaned.
- `auto_download` runs only during setup/start when no binary exists; there
  are no background loops or silent self-updates. It is enabled by default;
  set `auto_download = false` to prevent network downloads.
  `:PicoLSPUpdate` explicitly re-downloads the configured/pinned version with
  verification. If `opts.cmd` is set, update refuses and reports the override.

Server stderr/logs are appended to `opts.log_file` or
`stdpath('cache')/picolsp/picolsp.log`; each session starts with a timestamped
plugin/server version header.

## Commands and default mappings

No default keybindings are installed. User commands:

| Command | Purpose |
|---|---|
| `:PicoLSPRestart` | Restart the PicoLSP language client. |
| `:PicoLSPLog` | Open the server log file. |
| `:PicoLSPBudget` | Open the Markdown budget breakdown for the active buffer. |
| `:PicoLSPInfo` | Show plugin, server, PICO-8, and budget protocol versions. |
| `:PicoLSPUpdate` | Download/verify and swap the configured server version. |
| `:PicoLSPEnableLua` | Switch the current buffer to filetype `pico8-lua` and attach. |

Suggested mappings:

```lua
vim.keymap.set('n', '<leader>pr', '<cmd>PicoLSPRestart<cr>', { desc = 'PicoLSP restart' })
vim.keymap.set('n', '<leader>pb', '<cmd>PicoLSPBudget<cr>', { desc = 'PicoLSP budget breakdown' })
vim.keymap.set('n', '<leader>pl', '<cmd>PicoLSPLog<cr>', { desc = 'PicoLSP log' })
```

## Run the workspace cart in PICO-8

The plugin exposes a helper for launching PICO-8 without installing a default
keymap:

```lua
require('picolsp').run_cart()
```

- It uses the current `.p8` buffer, or searches upward for the nearest `.p8`
  cart when invoked from an included `.lua` or nested workspace file.
- By default it saves the current modified buffer first (so PicoLSP save hooks
  run and PICO-8 reads the latest code), then launches
  `pico8 -run <cart>` detached.
- The PICO-8 executable comes from `pico8_cmd` in `setup()`, `$PICO8`, or
  `pico8` on `PATH`, in that order.
- Optional per-call overrides: `run_cart({ save = false })`,
  `run_cart({ cart = '/path/to/main.p8' })`, and
  `run_cart({ pico8_cmd = '/path/to/pico8' })`.
- It returns the resolved cart path on success, or `nil, err` on failure
  (also notifying with the error).

Wire up a lazy.nvim keymap in your plugin spec:

```lua
return {
  'asimmons91/picolsp.nvim',
  main = 'picolsp',
  ft = { 'pico8', 'pico8-lua' },
  opts = {
    -- Optional; otherwise uses $PICO8 or pico8 on PATH.
    -- pico8_cmd = '/path/to/pico8',
  },
  keys = {
    {
      '<leader>cpR',
      function() require('picolsp').run_cart() end,
      desc = 'PICO-8: run workspace cart',
    },
  },
}
```

## Linting, quick fixes, and fix/format on save

Lint diagnostics come from the server using its standard LSP diagnostics;
`lint.preset` defaults to `recommended` (`off` disables, `strict` adds
stricter checks). Use Neovim's built-in quick-fix UI
(`vim.lsp.buf.code_action()`, or LazyVim's default quick-fix mapping) to
apply a single lint quick fix or suppress a diagnostic with
`---@diagnostic`. The server advertises `source.fixAll.picolsp` for
document-scoped auto-fix all.

The save hook runs **both** lint auto-fix and formatting by default:
`fix_on_save = true` requests `source.fixAll.picolsp` and applies its edits
first, then `format_on_save = true` requests document formatting, then writes.
Newly added lint-fix code is therefore formatted before writing. Disable
either independently:

```lua
require('picolsp').setup({
  fix_on_save = false,     -- keep formatting, skip lint auto-fix
  -- format_on_save = false, -- skip formatting
})
```

If either step fails (for example a server error, verification/budget
refusal, timeout, or edit-application failure), the write is aborted: the
file is not modified, the buffer stays modified, and an error notification
names the failure. Buffers without an attached PicoLSP client write normally;
with both options `false` no save hook is installed.

## Formatting

Formatting uses the PicoLSP server's standard LSP document/range formatting
providers; the plugin does not add formatting commands or default keymaps.
Use Neovim's built-in `vim.lsp.buf.format()` for whole-buffer formatting and
`vim.lsp.buf.format({ range = { start, ['end'] } })` (or visual selection) for
range formatting. Suggested manual mapping:

```lua
vim.keymap.set('n', '<leader>pf', '<cmd>lua vim.lsp.buf.format({ async = false })<cr>', { desc = 'PICO-8 format buffer' })
```

Format on save is **enabled by default** for PicoLSP-attached buffers
(`pico8`, `pico8-lua`, and opted-in `lua` buffers according to
`lua_attachment`), together with `fix_on_save`. Before writing, the plugin
synchronously requests `source.fixAll.picolsp` (when `fix_on_save` is true),
applies the edits, then requests `textDocument/formatting` using the buffer's
`tabstop`/`expandtab` formatting options (when `format_on_save` is true), and
writes the file. Formatting behavior on failure matches the save hook above.

Formatter style options use the existing `settings` pass-through table and
the server's `picolsp` configuration section (`.picolsp.json` remains the
repo-shared config). For example:

```lua
require('picolsp').setup({
  settings = {
    formatter = {
      columnWidth = 80,
      lineEndings = 'preserve',
      quoteStyle = 'autoPreferDouble',
      callParentheses = 'none',
      spaceAfterFunctionNames = 'never',
      blockNewlineGaps = 'never',
      collapseSimpleStatement = 'never',
      sortRequires = false,
    },
  },
})
```

## Smart Enter and PICO-8 indentation

`smart_enter = true` (default) installs a buffer-local `<CR>` mapping for
`pico8` and `pico8-lua` buffers and a PICO-8-aware `indentexpr`. Plain `lua`
buffers keep their normal editing behavior, and an existing user buffer-local
`<CR>` mapping is not overwritten.

- Standard block openers (`function`, `if ... then`/`if ... do`, `for`,
  `while`, standalone `do`) insert an indented body line plus matching `end`;
  `repeat` inserts an indented body and `until`. `elseif`/`else` clauses indent
  their body without adding a duplicate closer, and standard openers with an
  inline body only add the indented line.
- PICO-8 shorthand `if (cond) stmt` / `while (cond) stmt` lines remain
  single-line constructs: Enter keeps the same indentation and never inserts
  `end` or increases indentation. `then`/`do` inside strings or comments is
  ignored, and `if (x)` without a body or `then`/`do` is not converted.
- The edit is one undo step, uses the buffer's `shiftwidth`/`expandtab`
  settings, preserves line endings, and puts the cursor at the end of the body
  indentation. Completion popups, active snippets, non-empty selections,
  multi-cursors, mid-line cursors, cart headers/non-code sections, `#include`
  lines, `-->8` markers, and multi-line long strings/comments use normal Enter.
- The client advertises the optional `picolsp.editing` capability
  independently of the budget protocol. When the server advertises
  `picolsp/enter`, the plugin validates the response and applies it atomically;
  a valid `status: "pass"` uses normal Enter. Missing capability, older
  servers, request errors/timeouts (100 ms), stale document versions, or
  malformed responses silently fall back to the local classifier. No per-Enter
  error notifications are shown.
- `smart_enter = false` removes the `<CR>` mapping but keeps the PICO-8
  `indentexpr`/`indentkeys` active for correct shorthand indentation.

PICO-8-aware indentation is also installed for `pico8`/`pico8-lua` buffers
when `smart_enter = false`; the normal Enter after a shorthand line stays at
the same indentation instead of inheriting Lua's block-opener indentation.

## P8SCII glyph completion

Newer PicoLSP servers provide standard LSP completion aliases for P8SCII glyphs:
typing `p8-left`, `p8-up`, `p8-o`, `p8-x-key`, `p8-heart`, `p8-jelpi`, or
another `p8-*` alias offers an item that inserts the canonical glyph (for
example `p8-up` → `⬆️`) and replaces the full alias. Aliases work in Lua code
and inside strings/comments, and are not offered in cart headers/non-code
sections, member context, `#include` lines, or `-->8` markers.

- **LazyVim, blink.cmp, nvim-cmp users:** keep `native_completion = false`
  (the default). Glyph items come through your existing completion engine's LSP
  source; no plugin configuration, snippet engine, or new dependency is
  required. If the popup does not open immediately after typing `p8-`, finish
  typing an alias letter or press `<C-Space>` (LazyVim's completion keymap).
- **Bare/minimal Neovim:** opt in with `native_completion = true` to enable
  Neovim's built-in `vim.lsp.completion` for PicoLSP buffers plus a targeted
  `p8-*` autotrigger that opens completion in code, strings, and comments.
  Requires a server release at or above
  `MIN_GLYPH_COMPLETION_SERVER_VERSION` (`0.6.0`); older servers/dev builds
  quietly leave completion unchanged. Do not combine this option with
  LazyVim/blink.cmp/nvim-cmp completion stacks. It adds no default keymap,
  dependencies, or extra snippet engine; an optional manual mapping for bare
  setups is:

  ```lua
  vim.keymap.set('i', '<C-Space>', function() vim.lsp.completion.get() end, { desc = 'Complete' })
  ```

- **Older servers:** simply return no glyph items and cause no errors. The
  plugin does not enable completion or alter editor options
  (`iskeyword`/`completeopt`/`omnifunc`) by default.
- Supporting servers also resolve PICO-8's built-in button/Shift glyph
  constants (for example `btn(⬆️)`) as numeric constants without
  `undefined-global`.
- **Manual LazyVim smoke check:** with `native_completion = false`, type
  `p8-up` in code and in a string, press `<C-Space>` if the popup does not
  open automatically, accept the glyph item, and verify the full `p8-up` alias
  is replaced by `⬆️` while non-glyph completions remain absent inside
  strings/comments.

## Statusline and budget snapshots

```lua
local budget = require('picolsp').statusline(bufnr) -- compact text or ""
local status = require('picolsp').status(bufnr)
-- status = { text, snapshots, primary } or nil
local hl = require('picolsp').statusline_highlight(bufnr)
-- 'PicoLSPBudgetOk' | 'PicoLSPBudgetWarn' | 'PicoLSPBudgetOver'
```

The compact format is shared with the VS Code extension:

```text
<prefix> <tokenUsed>/<tokenLimit> tok · <charUsed>/<charLimit> ch<flags><parents>
```

- `prefix`: `PICO-8` for carts, `PICO-8 (standalone)` for standalone units.
- `flags`: ` !` for warning level, ` !!` for over-limit.
- `parents`: ` (+N)` for an included `.lua` with multiple parent carts; parent
  snapshots are sorted by `unit.uri` ascending and the first is `primary`.

Active buffer selection follows the cart/standalone snapshot for that buffer,
or the parent cart snapshots for an included `.lua`; unrelated buffers return
`""` / `nil`. Multiple open carts follow the active buffer (no workspace
aggregation).

Default statusline item:

```lua
vim.o.statusline = "%<%f %h%m%r%=[PicoLSP] " .. "%{require('picolsp').statusline()}"
```

lualine component:

```lua
require('lualine').setup({
  sections = {
    lualine_x = {
      {
        function() return require('picolsp').statusline() end,
        cond = function() return require('picolsp').statusline() ~= '' end,
        color = function()
          local hl = require('picolsp').statusline_highlight()
          local resolved = vim.api.nvim_get_hl(0, { name = hl, link = false })
          return { fg = resolved.fg and string.format('#%06x', resolved.fg) or nil }
        end,
      },
    },
  },
})
```

heirline component:

```lua
local Budget = {
  provider = function() return require('picolsp').statusline() end,
  hl = function()
    return { fg = nil, bg = nil } -- apply require('picolsp').statusline_highlight() linkage in your theme
  end,
}
```

Highlight groups `PicoLSPBudgetOk`, `PicoLSPBudgetWarn`, and
`PicoLSPBudgetOver` default-link to `Normal`, `DiagnosticWarn`, and
`DiagnosticError`. The `PicoLSPBudget` `User` event fires on snapshot and
active-context changes with `data.uri`.

`opts.statusline = { enabled = true, format = function(snapshot, state)
return ... end }` can override the compact text; `state` contains `snapshots`,
`primary`, `uri`, `bufnr`, and `parents`.

## Budget breakdown

`:PicoLSPBudget` opens a Markdown scratch buffer with one section per relevant
snapshot (a parent section per cart for an included `.lua`), totals, the
contribution table, and `This file contributes: ... (occurrences: N)` for
included files. Breakdown data comes from stored protocol snapshots only.

## Version compatibility and fallback

On server initialization the plugin checks `serverInfo.version` and the
server's `experimental.picolsp.budget.versions` capability:

- A server older than `MIN_SERVER_VERSION` (`0.5.0`) or with no common
  budget protocol version shows a clear error naming the plugin version,
  required minimum server version, and detected version, and disables custom
  budget features. Standard LSP features (code lens, diagnostics, hover)
  remain enabled and provide complete budget feedback.
- A newer server is allowed; features are negotiated by capabilities.
- A missing or unparseable version warns once and proceeds cautiously,
  enabling the custom protocol only if capabilities negotiate.
- Unknown JSON fields are ignored for forward compatibility.

## Health check and tests

`:checkhealth picolsp` reports setup status, `.p8` filetype detection
registration, the `.lua` detection policy, PicoLSP LSP config/enabled state,
the resolved binary and server version, active clients, log path, and stored
snapshot count.

Run the headless unit tests from this repository root:

```sh
nvim --headless -u tests/minimal_init.lua
```

Real-server integration tests use released server binaries. Download a
PicoLSP `0.5.0` binary from the
[`v0.5.0` release](https://github.com/asimmons91/picolsp/releases/tag/v0.5.0)
and a `0.4.0` binary from the
[`v0.4.0` release](https://github.com/asimmons91/picolsp/releases/tag/v0.4.0),
then point the test environment at them (integration tests are skipped when
either variable is unset):

```sh
./scripts/download-test-servers.sh
PICOLSP_TEST_SERVER="$PWD/test-bin/current/picolsp" \
PICOLSP_TEST_OLD_SERVER="$PWD/test-bin/old/picolsp" \
nvim --headless -u tests/minimal_init.lua
```

`scripts/download-test-servers.sh` downloads and checksum-verifies the current
pinned server release and the previous `0.4.0` server release into the
Git-ignored `test-bin/` directory (Linux/macOS). `mise run test` runs the same
headless command with `mise.toml`'s pinned Neovim version after you export the
two server variables.

The tests cover configuration/SemVer helpers, downloader and checksum
verification (using a fake archive and mocked downloader), PATH/cmd/cache
binary resolution, statusline formatting/selection, breakdown Markdown,
filetype/ftdetect detection (`pico8-lua` versus `lua`), health-check output,
and real-server integration over stdio (filetype detection, settings,
statusline, commands, opt-in, restart, version mismatch handling, and
format-on-save success/disable/error-abort behavior).

## Suggested configuration schema association

The server repository's configuration schema lives at
`https://github.com/asimmons91/picolsp/blob/main/docs/schemas/picolsp.schema.json`.
Add a `$schema` line to `.picolsp.json` for editor completion (point at a
local PicoLSP checkout or the raw schema URL if your editor supports remote
schemas):

```json
{
  "$schema": "https://raw.githubusercontent.com/asimmons91/picolsp/main/docs/schemas/picolsp.schema.json"
}
```
