#!/usr/bin/env python3
"""mutate-qm129.py -- RETIRED by QM-199 (2026-12-10). NOT in mutations.sh.

QM-129 proved the LOW STOCK notice counted what can be ROUTED (each holder's
units above its floor, the bank alt as a sink) and not the whole account. It
aimed at `Judge.StockPass` / `Judge.RoutableShare`.

QM-199 retired those readers with the account-wide floor:

  MA  the pass counts the WHOLE account as routable -> there is no pass
  MB  the floor subtraction is dropped              -> there is no floor
  MC  the bank alt's units under ITS floor count    -> there is no routing
  MD  `low` uses `<=`                               -> there is no `low`
  ME  `missing` no longer clamps at 0               -> there is no `missing`
  MF  the unknown path returns 0 instead of unknown -> there is no notice

The SHORTFALL arithmetic the player still sees is the BUY list, re-sourced by
QM-199 to the per-toon demand pass; buy.lua [2]/[8] pin its gaps, its
"cannot say" for a blind Syndicator, and that no bank spare is netted.
"""
import sys

print("mutate-qm129.py: RETIRED by QM-199 -- StockPass/RoutableShare are gone; "
      "buy.lua [2]/[8] pin the surviving shortfall.")
sys.exit(0)
