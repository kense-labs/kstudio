# Archived model checks

All 43 properties in `retired/` concern removed features. They are preserved for historical regression checks only. The referenced application sources are no longer present, so no implementation correspondence is claimed.

Run `bash specs/tla/verify.sh /path/to/dmoka/skills` with revision `d1006e14b02b3aa8ea2c4e7532eeeb6db1b41ede`, Java 21 and TLA2TOOLS_JAR pointing at tla2tools 1.7.4. The script checks both frozen configurations, action coverage and negative controls.

The current window coordinate model is in [window-zoom.smt2](../smt/window-zoom.smt2).
