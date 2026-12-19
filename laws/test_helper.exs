# The Lynx laws of plans/formal-verification.md. Run them with
#
#     MIX_ENV=laws mix test
#
# which needs Elan with `lake` on the path; the root `lean-toolchain` file
# names the Lean version Lynx is built with.
#
# Each `laws` group is one test, and Lean proves the groups in parallel, so
# every group gets ten minutes.
ExUnit.start(timeout: :timer.minutes(10))
