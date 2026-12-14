-- Lint for the addon's own files. The client's API is some thousands of
-- globals no list here would keep up with, so a global read is not checked;
-- one written is, but for the saved variables.
std = "lua51"
max_line_length = false
exclude_files = { "Data.lua", "tests", "pipeline", ".github" }
-- A name used again in a narrower place, an `_` for a value not wanted, a
-- branch left empty with a comment that says why, and a table filled in after
-- it is put in a list are all meant.
ignore = { "113", "143", "431", "542", "21./_", "331" }
globals = { "BetterGearUpgradesDB", "BetterGearUpgradesOptions" }
