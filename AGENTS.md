# AGENTS.md

## Repository state
- This is the standalone Neovim 0.11+ plugin repository for PicoLSP
  (`asimmons91/picolsp.nvim`). It is a thin client over Neovim's built-in
  `vim.lsp.config()` / `vim.lsp.enable()` APIs and has no dependency on
  `nvim-lspconfig`, Mason, or a statusline plugin.
- Layout: `lua/picolsp/` (`init.lua` setup/LSP client/autocmds/save hook/
  smart Enter integration/native completion attach lifecycle, `config.lua`
  constants/defaults/SemVer/validation, `enter.lua` PICO-8 local classifier/
  indentexpr/plan validation, `completion.lua` opt-in built-in completion
  trigger/guards/convert shim, `binary.lua` path/cache resolution,
  `download.lua` verified GitHub Release downloads, `commands.lua`,
  `filetype.lua`, `health.lua`, `sha256.lua`, `statusline.lua`, `uri.lua`),
  `ftdetect/picolsp.lua` (`pico8` and workspace `pico8-lua` detection),
  `plugin/picolsp.lua` (load guard only), `tests/` (headless Lua unit and
  real-server integration specs), `scripts/download-test-servers.sh`, CI/release
  workflows, `mise.toml`, `.opencode/skills/code-review/SKILL.md`, and
  `README.md`/`CHANGELOG.md`.
- Current plugin version constants live in `lua/picolsp/config.lua`:
  `PLUGIN_VERSION` (`0.6.0`), `MIN_SERVER_VERSION` (`0.6.0`),
  `PINNED_SERVER_VERSION` (`0.6.0`),
  `COMPATIBLE_SERVER_SERIES` (`0.6`), `LATEST_PATCH_VERSION`
  (`latest-patch`), `MIN_GLYPH_COMPLETION_SERVER_VERSION` (`0.6.0`),
  `SUPPORTED_BUDGET_PROTOCOL_VERSIONS` (`{ 1 }`),
  `SUPPORTED_EDITING_PROTOCOL_VERSIONS` (`{ 1 }`), and
  `TARGET_PICO8_VERSION` (`0.2.7`). Release tags are `vX.Y.Z`
  and must match `PLUGIN_VERSION`; the release workflow validates the tag and
  runs the headless tests before creating a GitHub Release.
- `mise.toml` pins Neovim `0.13.0` and defines `mise run test` (`nvim
  --headless -u tests/minimal_init.lua`). CI runs the same headless suite on
  Neovim `v0.11.7`, `v0.12.7`, and `v0.13.0` after
  `./scripts/download-test-servers.sh`. Real-server integration tests run when
  `PICOLSP_TEST_SERVER` and `PICOLSP_TEST_OLD_SERVER` are set (otherwise they
  are skipped with a message); `scripts/download-test-servers.sh` fetches and
  checksum-verifies the pinned current server and previous `0.4.0` release
  into Git-ignored `test-bin/`.
- `origin` is `git@github.com:asimmons91/picolsp.nvim.git`. Test binaries,
  artifacts, logs, and `.DS_Store` are ignored and must not be committed.
  The user-managed `.opencode/skills/code-review/SKILL.md` skill is part of
  this repository.

## Sources of truth (read before editing docs or code)
- `README.md` — user-visible behavior, setup options, filetype/LuaLS
  coexistence, commands, statusline/breakdown, download security, health
  check, and test instructions.
- `CHANGELOG.md` — Keep a Changelog history and release links; add
  user-visible changes under `[Unreleased]`.
- `lua/picolsp/config.lua` — authoritative defaults, option validation,
  version constants, and the `picolsp` settings pass-through shape.
- `lua/picolsp/init.lua` — setup lifecycle, `vim.lsp.config` registration,
  capabilities, save hook, commands, autocommands, and option resolution.
- `.github/workflows/{ci,release}.yml`, `mise.toml`, and `scripts/` —
  actual test/release/version-pinning behavior; keep docs and workflow in
  sync.
- PicoLSP server repository `asimmons91/picolsp`:
  - `docs/specs/PHASE_11.md` — smart Enter / PICO-8 indentation behavior and
    the hybrid plugin-local + optional `picolsp/enter` helper contract.
  - `docs/specs/PHASE_12.md` — P8SCII `p8-*` glyph completion and built-in
    glyph constants; Neovim requirements are the opt-in `native_completion`
    feature and LazyVim guidance (§7.4/§7.5), with no dependency or default
    keymap additions.
  - `docs/PROTOCOL.md` — optional custom budget protocol v1 and capability
    negotiation (`picolsp/budget`, `picolsp.getBudget`).
  - `docs/specs/{formatting,linting,config}.md` and
    `docs/schemas/picolsp.schema.json` — server-owned formatting, lint,
    settings, and schema behavior; the plugin only bridges settings and
    standard LSP actions.
  - `docs/specs/quirks.md` and `docs/specs/dialect.md` — PICO-8 0.2.7
    dialect/runtime behavior; do not invent client-side PICO-8 semantics.
- Main PicoLSP `AGENTS.md` in `asimmons91/picolsp` for the same repository,
  commit, branch, and PR review conventions.

## Locked constraints (do not violate without explicit user decision)
- **Thin, standard-LSP-first plugin:** keep language intelligence in the
  server. Standard LSP must deliver complete functionality (diagnostics,
  navigation, formatting, quick fixes, code lens, hover); the custom budget
  protocol is optional and capability-negotiated only. Only advertise/handle
  custom capabilities when negotiated, keep them independent of other custom
  protocols, and preserve standard LSP fallback when disabled by settings or
  workspace config. Any future custom editing helper must be optional with a
  synchronous local fallback as specified in server Phase 11.
- **Neovim support:** target Neovim 0.11+ and the CI matrix
  (`v0.11.7`, `v0.12.7`, `v0.13.0`); keep tests/commands working across the
  matrix. Use built-in `vim.lsp.config` / `vim.lsp.enable`; no new dependency
  on `nvim-lspconfig`, Mason, statusline plugins, or network services beyond
  the verified server downloader.
- **PICO-8 and versioning:** target PICO-8 `0.2.7`; versions remain in the
  `0.x` series until the maintainer explicitly declares `1.0.0`. Keep
  `PLUGIN_VERSION`/README/CHANGELOG/release tag consistent, and update
  `MIN_SERVER_VERSION`, `PINNED_SERVER_VERSION`, and
  `SUPPORTED_BUDGET_PROTOCOL_VERSIONS` only when server compatibility/pinning
  changes. Use Semantic Versioning and Keep a Changelog.
- **Server binary resolution/download contract (Phase 13):** resolution order
  is `opts.cmd` → `picolsp` on `PATH` → cached highest compatible
  `stdpath('data')/picolsp/<version>/` (pinned baseline/exact cache when
  `auto_download = false` or exact pin) → verified release download when
  `auto_download` is true (default); a failed discovery/download must not
  prevent Neovim from starting. The plugin declares
  `COMPATIBLE_SERVER_SERIES` (`0.6`) validated against
  `MIN_SERVER_VERSION`/`PINNED_SERVER_VERSION`; default
  `server_version = "latest-patch"` selects the latest stable same-series
  patch `>= MIN_SERVER_VERSION` via the public GitHub Releases API (24h
  metadata cache, no auth token), while exact SemVer pins remain exact.
  Server minor/major releases require a new plugin release updating the
  declared series. Downloads use HTTPS release assets + `checksums.txt`
  SHA-256 verification + safe extraction + extracted binary `version --json`
  validation, fail closed on missing/mismatched entries, skip incomplete
  candidates to the next lower eligible patch/baseline, clean temporary
  files, and never weaken verification. Cache retention keeps active,
  baseline, and at most one previous verified patch. Startup schedules one
  bounded asynchronous check for newer compatible patches and activates them
  on the next server start/restart; no persistent loops or silent plugin
  self-updates. `:PicoLSPUpdate` resolves/downloads the latest compatible
  patch (or exact configured version), swaps and restarts clients, reports
  the actual version, and must refuse to overwrite an explicit `opts.cmd`;
  `opts.cmd`/`PATH` overrides remain authoritative and skip discovery.
- **Filetype/attachment behavior:** `.p8` is `pico8`; workspace `.lua` files
  use `pico8-lua` under `lua_attachment = "auto"`; keep `auto`/`always`/
  `never` semantics and plain-Lua/LuaLS coexistence from README intact. Do
  not install formatting commands or unrelated default keybindings;
  formatting uses Neovim's `vim.lsp.buf.format()` through standard LSP. The
  Phase 11 smart-Enter buffer-local `<CR>` mapping + PICO-8 `indentexpr` are
  the explicit exception for `pico8`/`pico8-lua` (never plain `lua`, honor
  `smart_enter = false`, and do not overwrite an existing user buffer-local
  `<CR>` mapping); keep the local classifier as the baseline/fallback for the
  optional capability-negotiated `picolsp/enter` helper.
- **Save-time behavior:** `format_on_save` and `fix_on_save` default to
  `true`; on an attached buffer the save hook runs `source.fixAll.picolsp`
  then `textDocument/formatting` and aborts the write with an error
  notification if either fails; buffers without an attached client write
  normally. Preserve existing `BufWritePre`/`Post` and write-path semantics
  (including `write_buffer` event-ignore handling) when changing hooks.
- **No non-code edits:** cart headers, section delimiters, non-code sections,
  `-->8` marker text, and `#include` directives are never edited; any plugin
  edit path must preserve bytes outside Lua code regions and all line endings
  handled by the server.
- **Docs/decision style:** match existing concise Markdown wrapped near 80
  columns with plain bullets/tables and links to related docs. This is a
  hobby side project: never add team-size, effort, or timeline estimates
  (for example "2 developer-weeks") to docs or plans. Record new decisions
  explicitly in the docs rather than only in chat. Update README/CHANGELOG
  for user-visible behavior and keep version pins/commands in sync with
  tests, scripts, and workflows.

## Git conventions
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<optional scope>): <lowercase imperative summary>` (e.g. `feat(parser): add lossless CST support`), with an optional body/footer for rationale and breaking changes (`!` or `BREAKING CHANGE: ...`). Use the standard types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`.
- Branch names use `<type>/<kebab-case-summary>` with the same types, lowercase letters/digits/hyphens only, no personal names or spaces; e.g. `feat/phase-1-frontend`, `fix/shared-lua-rename`, `docs/phase-2-spec`, `ci/release-workflow`. Branch from `main` and keep the type consistent with the branch's primary commits.

## Pull requests and code review
- After opening a new PR, automatically run the `code-review` skill (`@code-review`) in PR mode against that PR's head before reporting the PR as ready; do not wait for the user to ask. The skill is checked in at `.opencode/skills/code-review/SKILL.md`.
- Code review is capped at a maximum of **5 rounds** per PR. Fix every reported finding, commit the fix, and push it to the same PR. Re-run `@code-review` after each push until a round finishes with complete coverage, zero unresolved candidates, and zero findings (`No issues found. Checked for bugs, edge cases, concurrency, and project-convention compliance.`) or the 5-round cap is reached.
- If the 5-round cap is reached with remaining findings, post them as a PR comment with severity `critical`, `high`, `medium`, or `low` for manual review instead of running another automated round.
- A PR is mergeable only after it has passed **at least one** complete, clean `@code-review` round on the current PR head, or, if the 5-round cap is reached with remaining findings, after those findings are posted with severity and manually reviewed/accepted. Any new push resets the clean-round count; incomplete or blocked reviews do not count as passing rounds.
- Make merge readiness visible in the PR summary/comments (e.g., review round count and result). Only post review comments to GitHub when the user explicitly requests it; otherwise run the review and apply/report fixes in the working session. The cap-reached remaining-findings comment above is the only automatic exception.
