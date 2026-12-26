local t = require("tests.harness")
require("tests.config_spec")
require("tests.sha256_spec")
require("tests.download_spec")
require("tests.statusline_spec")
require("tests.filetype_spec")
require("tests.run_cart_spec")
require("tests.enter_spec")
require("tests.completion_spec")
require("tests.plugin_spec")
local has_current = vim.env.PICOLSP_TEST_SERVER and vim.env.PICOLSP_TEST_SERVER ~= ""
local has_old = vim.env.PICOLSP_TEST_OLD_SERVER and vim.env.PICOLSP_TEST_OLD_SERVER ~= ""
if has_current and has_old then
  require("tests.integration_spec")
else
  print(
    "Skipping real-server integration tests; set PICOLSP_TEST_SERVER (0.6.0) and "
      .. "PICOLSP_TEST_OLD_SERVER (0.4.0) to server binaries to run them."
  )
end
t.run()
