# Changelog

All notable changes to the PicoLSP Neovim plugin are documented here. This
project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). Versions remain in
the `0.x` series until the maintainer explicitly declares the project ready
for `1.0.0`.

## [Unreleased]

## [0.7.0] - 2026-12-29

- Updated compatibility to PicoLSP server series `0.7` with minimum/baseline
  server `0.7.0` for the server table self-binding and LuaCATS annotation
  completion release; budget and editing protocol versions remain `1`.

## [0.6.1] - 2026-12-26

- Added Phase 13 automatic same-series server bugfix updates: declares
  compatible server series `0.6`, defaults `server_version = "latest-patch"`
  with exact SemVer pin/`auto_download = false` opt-out, discovers the latest
  stable `0.6.x` patch via the GitHub Releases API with 24h metadata caching,
  skips incomplete candidates, verifies archive SHA-256 plus extracted
  binary `version --json`, keeps active/baseline/one previous cached patch,
  schedules one non-blocking startup check for next-restart activation, and
  makes `:PicoLSPUpdate` resolve/activate immediately with actual resolved
  version reporting. `:PicoLSPInfo`/health expose compatible series, source,
  and resolved version.

## [0.6.0] - 2026-12-26

- Requires Neovim 0.11+ and PicoLSP server `0.6.0` or newer; pins server
  `0.6.0` while keeping budget and editing protocol version 1.
- Added Phase 11 smart Enter and PICO-8-aware indentation for `pico8` and
  `pico8-lua` buffers with a default-on `smart_enter` setup option: matching
  `end`/`until` insertion for standard block openers, clause indentation,
  shorthand `if`/`while` same-indent/no-`end` behavior, atomic undo/cursor
  handling, guard coverage, and a local classifier fallback.
- Advertise the optional `picolsp.editing` capability and use the server's
  `picolsp/enter` helper when negotiated, with silent fallback to the local
  classifier for older servers, errors, timeouts, stale versions, or malformed
  responses. Plain Lua buffers and existing user `<CR>` mappings are not
  overridden.
- Added Phase 12 opt-in `native_completion` (default false) enabling Neovim's
  built-in `vim.lsp.completion` plus a targeted `p8-*` trigger for supporting
  servers (`MIN_GLYPH_COMPLETION_SERVER_VERSION = 0.6.0`), with guard/dedupe
  handling, a glyph accept-time conversion shim, and no dependencies or
  default keymaps; LazyVim/blink.cmp/nvim-cmp users keep it off and use their
  existing completion engine.
- Documented server-provided P8SCII `p8-*` glyph completion aliases and
  built-in button/Shift glyph constants, including LazyVim `<C-Space>`
  guidance, in the README.

## [0.5.1] - 2026-12-24

- Added `require('picolsp').run_cart()` helper and `pico8_cmd` setup option to
  save the current buffer and launch the workspace cart in PICO-8
  (`pico8 -run <cart>`), with lazy.nvim keymap documentation.

## [0.5.0] - 2026-12-24

- Extracted the Neovim plugin from the PicoLSP monorepo into the standalone
  `asimmons91/picolsp.nvim` repository with a root lazy.nvim-compatible layout.
- Enabled verified server auto-download by default (`auto_download = true`);
  set `auto_download = false` to require a server on `PATH`, via `cmd`, or in
  the plugin cache.
- Updated `:checkhealth picolsp` to report an uncached server binary without
  starting a network download.
- Added a pure-Lua SHA-256 fallback for Neovim 0.11, where `vim.fn.sha256()`
  rejects binary strings containing NUL bytes, so verified server downloads
  work on Neovim 0.11.
- Added standalone installation, lazy.nvim/LazyVim, download security, usage,
  testing, and configuration documentation.
- Requires Neovim 0.11+ and PicoLSP server 0.5.0+; pins server 0.5.0 and
  budget protocol version 1 for custom budget features.
- Includes the existing plugin feature set: filetype detection and LuaLS
  coexistence, verified server downloads/`:PicoLSPUpdate`, statusline and
  Markdown budget breakdown, commands, health check, lint quick fixes + save
  auto-fix, formatter integration with format on save, and version checks.

[Unreleased]: https://github.com/asimmons91/picolsp.nvim/compare/v0.7.0...HEAD
[0.7.0]: https://github.com/asimmons91/picolsp.nvim/releases/tag/v0.7.0
[0.6.1]: https://github.com/asimmons91/picolsp.nvim/releases/tag/v0.6.1
[0.6.0]: https://github.com/asimmons91/picolsp.nvim/releases/tag/v0.6.0
[0.5.1]: https://github.com/asimmons91/picolsp.nvim/releases/tag/v0.5.1
[0.5.0]: https://github.com/asimmons91/picolsp.nvim/releases/tag/v0.5.0
