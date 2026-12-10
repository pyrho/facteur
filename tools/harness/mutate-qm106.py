#!/usr/bin/env python3
"""mutate-qm106.py -- RETIRED by QM-199 (2026-12-10). NOT in mutations.sh.

QM-106 proved the blocked-floor hint carried ONE bind word: the composed line and
`Judge.BindWord` could not spell the same item two ways ("soulbound" vs "BoP").
The hint itself (`Main.FloorHint` fed by `Judge.FloorStatus`) is retired with the
account-wide floor:

  MA  the hint composes its own static "soulbound"  -> there is no hint
  MB  the record stores "Soulbound" for every item  -> there is no record
  MC  FloorStatus stops exposing blockedWord        -> FloorStatus is gone

`Judge.BindWord` itself SURVIVES (an item verdict still names BoP/Soulbound);
what died is its consumer in the floor hint. If a future surface composes a bind
word again, "one composition point per derived word" still applies -- re-pin it
against that surface, not this file.
"""
import sys

print("mutate-qm106.py: RETIRED by QM-199 -- the blocked-floor hint is gone; "
      "Judge.BindWord survives for the item verdict (pinned in qm029/qm020a).")
sys.exit(0)
