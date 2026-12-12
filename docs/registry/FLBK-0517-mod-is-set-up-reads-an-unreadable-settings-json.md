---
id: FLBK-0517
kind: fallback
title: mod_is_set_up reads an unreadable settings.json as listing no plugin folders
disposition: accepted
reason: "A settings.json that does not parse, or is not an object, is refused by _plan_settings in the same run, so the mod's state never decides that run's outcome. An env that is not an object reads as the mod not set up: a run without --mod then leaves the mod and env alone, and --mod reports the env as fatal."
reopen_when: A run proceeds and writes settings.json while _listed_plugin_dirs could not read it, so the mod's link or entry is changed on a guess.
affects:
  - reglib/setup.py
symbols:
  - reglib/setup.py::_listed_plugin_dirs
created: 2026-11-09
---

The function answers one question, whether the mod's entry is listed, before _plan_settings reads the same file and reports every way it can be unreadable. Raising here would report the same fault twice, from a function that only asks.
