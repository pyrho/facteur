#!/bin/bash
# mutations.sh -- QM-084: every mutation script must APPLY and be CAUGHT.
#
# The defect this closes: a later card rewrote the code a mutant's `old_string`
# matched. The mutant could not be applied, the script printed INVALID and exited
# 0, and a reader saw `survived=0` and believed the behaviour was proven. It was
# not -- it was untested, and the number of working mutants had silently fallen
# from 5 to 1 (QM-070), and from 4 to 3 (QM-077).
#
# So an unappliable mutant is a RED GATE, exactly like `TOTAL ok=0` is a tooling
# failure rather than a pass. This sweep fails on ANY of:
#
#   invalid > 0     a pattern moved, or the suite never ran -- nothing was proven
#   survived > 0    the mutant applied and the suite still passed -- vacuous check
#   no summary      the script crashed; a crash must not read as a skip
#   ANCHOR MISSING  a symbol the mutants target is gone -- named BEFORE applying
#   exit != 0 with a clean summary -- an inconsistent script
#
# Usage:
#   bash tools/harness/mutations.sh                        # the whole sweep
#   bash tools/harness/mutations.sh mutate-qm070.py ...    # just these
#   bash tools/harness/mutations.sh --list                 # what is in the sweep
#
# Anchors: every script in the sweep carries one or more header lines
#
#       -- anchors: <file under src/Facteur>: <symbol>[, <symbol>...]
#
# naming the code its mutants patch. The sweep greps each symbol first, so a
# rewrite that moves the code reads as `ANCHOR MISSING -- script :: file: symbol`
# instead of a pile of APPLY FAILED lines. Cheap to read; cheaper than a diff.
# A mutant that patches the HARNESS itself anchors `tools/harness/<file>`; those
# resolve against $HARNESS (the tree being swept), not $SRC -- QM-202.
#
# Dialects: the canonical final line is
#       caught=N survived=M invalid=K of T
# Three live scripts (pricesgate, upgrade, upgrade-pawn) still end with the older
# `caught N of M`; the sweep accepts it and derives survived/invalid from their
# own SURVIVED / INVALID lines. Anything else is NO SUMMARY and fails.
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
# Linux gateway: no cygpath -- POSIX paths are already what python3 and git
# want there; only git-bash needs the /c/ -> C:/ conversion.
if command -v cygpath >/dev/null 2>&1; then
    HERE_W="$(cygpath -m "$HERE")"        # python3 is a native exe: no /c/... paths
else
    HERE_W="$HERE"
fi
REPO="$(cd "$HERE/../.." && pwd)"
if command -v cygpath >/dev/null 2>&1; then
    REPO_W="$(cygpath -m "$REPO")"   # native git cannot open an MSYS /c/... path
else
    REPO_W="$REPO"
fi
# QM-105: ONE tree for the whole sweep. QM_SRC / QM_HARNESS let a caller point the
# sweep at a frozen export (a copy no worker can write to); without them the tree
# next to this script is it. They are EXPORTED, so the per-script mutants and the
# anchor guard below can never disagree about which src/ is under test -- the
# anchor guard read $SRC while 40 scripts read their own hardcoded repo.
SRC="${QM_SRC:-$REPO/src/Facteur}"
HARNESS="${QM_HARNESS:-$HERE}"
# python3 / node are NATIVE exes: they cannot open an MSYS /c/... path, and a
# native path in QM_MUT is the same trap one level down (a mutant copied to
# C:\c\Users\... reads as SURVIVED, not INVALID). Convert once, here.
if command -v cygpath >/dev/null 2>&1; then
    export QM_SRC="$(cygpath -m "$SRC")" QM_HARNESS="$(cygpath -m "$HARNESS")"
    export QM_NODE_MODULES="C:/Users/black/.local/facteur-tooling/node_modules"
    export QM_NODE="C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
else
    export QM_SRC="$SRC" QM_HARNESS="$HARNESS"
    export QM_NODE_MODULES="${FACTEUR_TOOLING:-/home/pyrho/.local/facteur-tooling}/node_modules"
    export QM_NODE="$(command -v node)"
fi

# The sweep. Every mutation script that guards shipped behaviour goes here; the
# UNREGISTERED check below fails a canonical-summary script that is missing.
# QM-174 RETIRED (script deleted, entry removed -- Midas owns market data, so the
# surfaces these guarded no longer exist; none guarded a surviving behaviour):
#   mutate-qm125.py  the scan recorder (Install/Update/Ladder/Aggregate/OnEvent)
#   mutate-qm128.py  the tooltip's market block (MarketGate/BuildMarket/MarketLines)
#   mutate-qm134.py  the AH panel's market view (strip, MarketLine/Of/On, panelmarket)
#   mutate-qm135.py  the commit rules + verify pass (Commit/Check/ArmVerify)
#   mutate-qm141.py  the scan observer + spinner (SyncScan/ScanLabel/ScanActive)
#   mutate-qm152.py  the scan-age marker (ScanMark/PriceLine/Scanning)
#   mutate-qm154.py  the volume bars and price line (VolH/PriceH)
#   mutate-qm162.py  the measured read cost, slicing and scan-end listener
#   mutate-qm166.py  the market view's stored-scan gate (MarketOn)
#   mutate-qm167.py  the connected price line (BAR_ALPHA)
#   mutate-qm171.py  the Catmull-Rom spline (CatmullRom/SplineRun)
#   mutate-qm180.py  the Orders X: a failed funnel fire prints its gate, and a
#                    decided group/floor leaves the page (Deficits/CancelGroup/Page)
#   mutate-qm182.py  the BUY press books only a PROVEN spend (BuySettle/BuyRow/Purse)
#   mutate-qm183.py  the EQUIP floor: verdict, DeliveryTo, both panels, the
#                    override gate, the floor/cap skip, the drawn order and the
#                    client's change event (VerdictOf/EquipReason/DeliveryTo/
#                    SetOverride/SkipReason, Equip.Refresh, BuildSections)
#   mutate-qm184.py  the BUY handoff stages native details and row feedback, never purchase
#   mutate-sellall.py  the vendor panel's confirmed SELL ALL: the confirmation
#                    gate, CANCEL, the per-sale fresh pass, one run per offer
#                    (OfferSellAll/ConfirmSellAll/CancelSellAll, Stacks)
# Surviving: qm126/131/136 (own-auction log), qm170 (agg memo), qm172 (price
# adapter), qm173 (Midas import), qm139/142/147/164/165 (panel width, rows, BUY, SELL).
SCRIPTS=(
    mutate-pricesgate.py
    mutate-qm062.py
    mutate-qm069.py
    mutate-qm070.py
    mutate-qm071.py
    mutate-qm075.py
    mutate-orders.py
    mutate-orders-auctionator.py
    mutate-orders-recipe.py
    mutate-qm239.py
    mutate-upgrade.py
    mutate-upgrade-pawn.py
    mutate-versionpair.py
    mutate-vendorpad.py
    mutate-qm088.py
    # Pre-QM-062 generation (QM-086). They printed their own dialect and had no
    # INVALID concept, so the sweep could only count them. Each one below was
    # re-read, its dead mutants retired with the retiring card written in the
    # file, converted to the canonical summary and registered here.
    # QM-205 (2026-12-10) RETIRED two of them into NOT-run stubs, because the
    # model they proved was deleted rather than moved (each file carries the
    # reason):
    #   mutate-qm021.py  the account-wide FLOOR MODEL (Allocate/WaterFill/
    #                    fillRank/grants) -- deleted by QM-199 (fa39480); its
    #                    suites were rewritten with it. 24 mutants lost their
    #                    code, 4 lost their checks.
    #   mutate-qm030.py  ux4 block [12] (one glyph per control, the two-hairline
    #                    caret, the EUI skin hand-off) -- ux4 was rewritten
    #                    wholesale by the same card. The behaviour still ships
    #                    UNGUARDED; the file carries the restore recipe.
    mutate-qm020f.py
    mutate-qm022.py
    mutate-qm023.py
    mutate-qm028.py
    mutate-qm029.py
    mutate-qm031.py
    mutate-qm032.py
    mutate-qm033.py
    mutate-qm034.py
    mutate-qm035.py
    mutate-qm036.py
    mutate-qm037.py
    mutate-qm041.py
    mutate-qm047.py
    mutate-qm049.py
    mutate-qm056.py
    mutate-qm059.py
    mutate-qm061.py
    mutate-qm087.py
    mutate-refresh.py
    mutate-qm091.py
    mutate-qm092.py
    mutate-qm093.py
    mutate-qm094.py
    mutate-qm095.py
    # QM-205 (2026-12-11) RETIRED into NOT-run stubs, anchored on code QM-199
    # (fa39480) deleted rather than moved:
    #   mutate-qm096.py  Short()'s roster policy -- Judge:Allocate's `st.bank`
    #                    and both needles (ux4 [7], qm021 [1]) went with the
    #                    floor model. The policy survives under mutate-qm196
    #                    `selfmail`.
    #   mutate-qm109.py  the Settings "Everyone needs" list (ClampOffset /
    #                    SetFloorOffset / PaintFloorRail): the list is deleted;
    #                    mutate-stock.py + stockux.lua pin the STOCK page.
    #   mutate-qm182.py  the BUY press's proven spend (BuySettle/BuyRow/Purse/
    #                    BuyDialogOpen are gone from UI/Auction.lua). The rule is
    #                    CHECK-ONLY now (ahpanel [13] f2/f3/f5).
    # QM-199 (2026-12-10) RETIRED the account-wide "Everyone needs" floor; the
    # scripts below aimed only at its surfaces and are now stubs carrying the
    # reason (NOT run): mutate-qm098 (LOW STOCK notice), mutate-qm101 (blocked
    # floor), mutate-qm106 (blocked-floor bind word), mutate-qm129 (routable
    # shortfall), mutate-qm187 (LOW STOCK hover). mutate-qm199.py holds the
    # retirement instead, and qm020a/qm020b/qm021/ux4 pin it.
    mutate-qm100.py
    mutate-qm102.py
    mutate-qm103.py
    mutate-qm107.py
    mutate-qm116.py
    mutate-qm119.py
    mutate-qm120.py
    mutate-qm115.py
    mutate-orderscopy.py
    mutate-mailmoney.py
    mutate-qm121.py
    mutate-qm127.py
    mutate-qm124.py
    mutate-qm132.py
    mutate-qm137.py
    mutate-qm138.py
    mutate-qm139.py
    mutate-qm140.py
    mutate-qm142.py
    mutate-qm143.py
    mutate-qm122.py
    mutate-qm123.py
    mutate-qm144.py
    mutate-qm145.py
    mutate-qm146.py
    mutate-qm147.py
    mutate-qm148.py
    mutate-qm149.py
    mutate-qm150.py
    mutate-qm153.py
    mutate-qm156.py
    mutate-qm157.py
    mutate-qm159.py
    mutate-qm161.py
    mutate-qm165.py
    mutate-qm164.py
    mutate-qm168.py
    mutate-qm170.py
    mutate-qm172.py
    mutate-qm173.py
    mutate-qm175.py
    mutate-qm176.py
    mutate-qm177.py
    mutate-qm179.py
    mutate-qm180.py
    mutate-qm181.py
    # QM-205: qm182's entry was left behind when QM-174 retired it (its own
    # anchor guard then fired on every run). Removed; qm184's was restored with
    # the anchors header its script had never carried, so it RUNS now.
    mutate-qm183.py
    mutate-qm189.py
    mutate-qm184.py
    mutate-qm188.py
    mutate-qm192.py
    mutate-stock.py
    mutate-qm193.py
    mutate-qm194.py
    mutate-qm195.py
    mutate-qm190.py
    mutate-qm196.py
    mutate-qm197.py
    mutate-sellall.py
    mutate-qm191.py
    mutate-qm198.py
    mutate-qm199.py
    # QM-208: the high-value AH rule (a stack netting >= 50s only has to not lose
    # to the vendor). One mutant deletes the exemption, one drops the loss guard.
    mutate-qm208.py
    mutate-qm200.py
    mutate-qm203.py
    # QM-201: the pure resolver (Core/Rules.lua). M1 is the QM-200 defect
    # itself, so the suite cannot go green with the veto eating the floor again.
    mutate-qm201.py
    # QM-202: the differential harness (old Judge vs ns.Rules). A differ that
    # cannot catch a difference is not evidence: its mutants break the COMPARISON
    # and the adapter, and one breaks Judge's own annotation so the QM-200
    # wording class cannot go vacuous.
    mutate-rules-diff.py
    # QM-210: the conjured refusal at the DECISION (verdict / skip kind /
    # DeliveryTo / SetOverride). mailmoney blocks [60]-[62] drive the real pass
    # and a real Fill, and assert the QM-159 gate counter stayed 0.
    mutate-qm210.py
    # QM-211: the floating collapse mark -- shown by Minimize, hidden by every
    # OnShow, anchored to the badge's own rect. ux2 block [10] drives the real
    # "_" click, the mark's OnClick, the combat queue and the saved-variable
    # diff.
    mutate-qm211.py
    # QM-213: the AH panel's two labelled sections. M1 drops the pile caption on
    # a non-empty pile; M2 draws it on an empty one (`SELL THIS · 0 items`).
    mutate-qm213.py
    # QM-214: the + ITEM popup is sized to its CONTENT (one grid), honest about
    # its press and keyboard-alive in both states: the fixed 340x200 backdrop,
    # a name-disabled ADD, a missing key path, a missing focus stand-down, a
    # wrong tooltip and a dropped __primary name each have to fail a named pin.
    # stockux [15] + euitheme [2].
    mutate-qm214.py
    # QM-217: the + ORDER cap autofill (Midas fair price) must never take a cap
    # the player typed, and must never plant a 0c cap on an unpriced item.
    mutate-qm217.py
    # QM-226: the collapse mark drags, remembers its spot (`ns.db.collapsePos`)
    # and clamps it on screen. A write outside the drop, a dropped clamp and a
    # drag that still fires the restore click each fail a named ux2 [11] pin.
    mutate-qm226.py
    # QM-229: the Orders header over its own cells (one column box, both TOPLEFT),
    # the row ground's contrast + stripe, and the badge drawn from the 128px
    # master. MA-MC fail orders [24], MD-MF fail qm119 [1]/[2].
    mutate-qm229.py
    # QM-227: the header's MINIMIZE rule (not the "_" glyph, whose ink sits below
    # the X's optical centre) and the STOCK footer that wraps at the live width
    # with its measured box reserved in the row window. M1 drops the reserve
    # (stockux [16]), M2 restores the glyph (ux2 [8]), M3 puts the footer's old
    # 16-unit inset back so the wrapped box lands on the BUY line (stockux [16]).
    mutate-qm227.py
    # QM-242: the POSTING PLAN ranks surplus by the gold ONE BAG SLOT of it is
    # worth and estimates the POST rows only. MA sorts by the group's total
    # (postingplan [4], whose fixture inverts totals vs slots), MB folds the
    # vendor tier into `est.` (postingplan [1]'s pinned header).
    mutate-qm242.py
    # QM-230: the resize grip is a solid stepped wedge (three 2-physical-px bars,
    # widths 12/8/4) with the title band's hover pair as its two states. MA
    # restores QM-197's three 1 px hairlines (qm230 [2] geometry pin), MB removes
    # the hover (qm230 [4] alpha pin).
    mutate-qm230.py
    # QM-232: the resize path is a kill switch (ns.db.flags.resize, OFF unless
    # exactly true). MA ignores the flag (every install resizable again), MB
    # creates the grip frame and hides it (a hidden frame still eats the mouse).
    # Both are caught by qm232 [1], which asserts no FacteurResizeGrip exists.
    mutate-qm232.py
    # QM-231: the + ORDER search's hot loop. MA fires the list per learned name
    # instead of one coalesced paint (itemindex [12] paint count), MB counts
    # Auctionator's price table in the rebuild stamp again (itemindex [11] builds).
    mutate-qm231.py
    # QM-233: proposal A on the ORDERS row. MA points the CAP cell at the price
    # field (a wrong-field ceiling), MB paints every state dot index 1 (one ink
    # for five states). Caught by orders [26] pins 3 and 4.
    mutate-qm233.py
    # QM-236: the bank panel's TAKE OUT verb -- the bank -> bags withdrawal for
    # another toon's demand. MA takes the bank count instead of the demand (80
    # for a need of 20), MB swaps the exact take's split for a whole-stack
    # pickup. Both are named failures in bankpanel [15].
    mutate-qm236.py
    # QM-237: RETRIEVE carries the demand rows only. MA brings the staged row
    # back for a `bank`-judged bank item, MB draws the empty section anyway
    # (`RETRIEVE (0)`); both are named failures in bankpanel [22].
    mutate-qm237.py
    # QM-238: the ORDERS row's state ink. MA paints every dot in the quiet ink
    # (missing as textMuted), MB puts the state ink back on the NAME (missing ->
    # AMBER, the defect the QM-235 render shows). Both are named failures in
    # orders [27] pin 1.
    mutate-qm238.py
    # QM-240: `/fac why <item>` names the gate that decided, in the gate's own
    # words. MA rephrases the vendor clause in the reader, MB prints an unknown
    # quote as `0c`. Both are named failures in the new qm240 suite ([1], [5]).
    mutate-qm240.py
    # QM-241: the AH panel's CAP WATCH. MA slips the boundary to `quote <= cap`
    # (an order exactly ON its cap offered as cheap), MB removes the five-row
    # cut (a wall of rows). Both are named failures in ahpanel [18] (c) / (e).
    mutate-qm241.py
    # QM-243: the fade slider. MA removes the hover lift (the window never gets
    # brighter under the mouse), MB skips the clamp on read (a hand-edited 0.2
    # draws at 20 %), MC leaves the bank panel out of the fade. Named failures
    # in qm243 [3], [4] and [2].
    mutate-qm243.py
    # QM-245: the SETTINGS page's vertical cursor. MA anchors the digest row and
    # the fade row to the SAME `top` literal again (the 0.29.46 report), MB lets
    # the digest row reserve no height for its own hint. Named failures in
    # qm245 [4] and [2].
    mutate-qm245.py
    # QM-247: the eased fade and the ITEMS page. MA puts the ease back to a
    # straight line, MB leaves the cancelled curve running on re-enter, MC puts
    # the ITEMS content back on the window (the 0.29.47 leak). Named failures in
    # qm247 [7], [5] and [1].
    mutate-qm247.py
    # QM-251: the BUY cap reads the LIVE price source, not the frozen recorder
    # store. MA restores the store-first order in B.MarketLine, MB drops Cap's
    # frozen sentence split, MC stops marking a stored line frozen. Named
    # failures in buy [4].
    mutate-qm251.py
    # QM-255: a short toon's floor claims the bank alt's stack whatever category
    # the item sits in (the player's rule: "should ALWAYS override any other
    # category this item belongs to"). MA restores the `auction` verdict as a
    # claim, MB drops HardGate, MC puts SkipReason's category half back as the
    # demand gate, MD drops the sink's own `Keep N here (bank alt)` mark. Named
    # failures in mailmoney [63] (a) / (e) / (b) / (f).
    mutate-qm255.py
    # QM-257: the HOLDER side of the same demand -- a toon's surplus above its own
    # floor goes to the bank alt when ANOTHER toon's floor is short of it. MA
    # removes the pass from the scan, MB ignores the gap (sends the whole
    # surplus), MC forgets the holder's own floor, MD drops the mailbox's
    # physical gates, ME bounces back an item the bank alt sent here. Named
    # failures in mailmoney [64] (a) / (a) / (b) / (c) / (h).
    mutate-qm257.py
)

# 2026-12-06: --changed <ref> = the FAST tier (see select_changed below). The full sweep is unchanged.
SELECT_REF=""
if [ "${1:-}" = "--changed" ]; then
    SELECT_REF="${2:?--changed needs a git ref}"
    shift 2
fi

if [ "${1:-}" = "--list" ]; then
    printf '%s\n' "${SCRIPTS[@]}"
    exit 0
fi

# FAST tier. Every script already declares the code it patches (`-- anchors: <file>: <symbols>`), so a change set
# selects its own mutants for free. A script runs when (1) it changed itself, (2) it anchors a src/Facteur file that
# differs from <ref>, or (3) it runs a harness suite (.lua) that differs from <ref> -- renaming a check is exactly how a
# needle goes stale, and a changed shared fixture (harness.lua) selects everything. Six NO-GOs in one week (stale
# needles, bad anchor headers) were all in scripts this rule selects. The summary line says SUBSET: a fast run is never
# mistaken for the full sweep, which still runs in full, async (qa-full.sh).
select_changed() {
    local ch_src ch_h script base f hit
    ch_src="$( { git -C "$REPO_W" diff --name-only "$SELECT_REF" -- src/Facteur
                 git -C "$REPO_W" ls-files --others --exclude-standard -- src/Facteur; } \
               | sed 's|^src/Facteur/||' | sort -u)"
    ch_h="$( { git -C "$REPO_W" diff --name-only "$SELECT_REF" -- tools/harness
               git -C "$REPO_W" ls-files --others --exclude-standard -- tools/harness; } \
             | sed 's|^tools/harness/||' | sort -u)"
    RUN=()
    for script in "${SCRIPTS[@]}"; do
        hit=0
        printf '%s\n' "$ch_h" | grep -qFx "$script" && hit=1
        if [ "$hit" = 0 ]; then
            while IFS= read -r f; do
                f="$(printf '%s' "${f%%:*}" | tr -d ' \t')"
                if [ -n "$f" ] && printf '%s\n' "$ch_src" | grep -qFx "$f"; then hit=1; break; fi
            done < <(sed -n 's/^-- anchors:[[:space:]]*//p' "$HERE/$script")
        fi
        if [ "$hit" = 0 ]; then
            for base in $(printf '%s\n' "$ch_h" | grep -E '\.lua$' || true); do
                if grep -qF "$base" "$HERE/$script"; then hit=1; break; fi
            done
        fi
        [ "$hit" = 1 ] && RUN+=("$script")
    done
    printf 'fast tier: %s of %s scripts selected by files changed since %s\n' \
        "${#RUN[@]}" "${#SCRIPTS[@]}" "$SELECT_REF"
}

if [ -n "$SELECT_REF" ]; then
    select_changed
    # MUTATIONS_DRY=1: print the selection and stop (how to see what a change set would run).
    if [ -n "${MUTATIONS_DRY:-}" ]; then printf '  %s\n' "${RUN[@]}"; exit 0; fi
elif [ $# -gt 0 ]; then
    RUN=("$@")
elif [ -n "${MUTATIONS_SCRIPTS:-}" ]; then
    # Debug/iteration only: a narrowed sweep says so in its last line, so it can
    # never be mistaken for the release gate.
    read -r -a RUN <<< "$MUTATIONS_SCRIPTS"
else
    RUN=("${SCRIPTS[@]}")
fi

[ -d "$SRC" ] || { echo "FAIL no tree at $SRC"; exit 2; }

# Every script copies src/ into a scratch tree per mutant. Give the sweep its own
# root: two runs sharing scratch/qm-mut delete each other's copies mid-run, and
# the storm of APPLY FAILED that follows reads as a red gate that is nobody's
# fault (it happened here: a concurrent run turned 42 of 105 mutants INVALID).
# The newest scripts already honour QM_MUT; this card brought the rest in line.
export QM_MUT="$REPO/scratch/qm-mut-sweep-$$"
mkdir -p "$QM_MUT"
cleanup() { case "$QM_MUT" in "$REPO"/scratch/qm-mut-sweep-*) rm -rf -- "$QM_MUT" ;; esac; }
trap cleanup EXIT INT TERM

# ---------------------------------------------------------------- anchors first
# Prints one FAIL line per missing symbol; returns 1 when anything is missing.
check_anchors() {
    local script="$1" line file syms sym n=0 bad=0 oldifs pat
    while IFS= read -r line; do
        n=$((n + 1))
        file="${line%%:*}"
        syms="${line#*:}"
        file="$(printf '%s' "$file" | tr -d ' \t')"
        # QM-202: a mutant may patch the HARNESS itself (a suite's own comparison
        # is worth mutating: an anchor on tools/harness/*.lua catches drift in the
        # differ, not only in src/). Those anchors are written repo-relative and
        # resolve against $HARNESS -- the same tree this sweep runs; everything
        # else stays under $SRC, exactly as before.
        base="$SRC"
        rel="$file"
        where="src/Facteur"
        case "$file" in
            tools/harness/*)
                base="$HARNESS"
                rel="${file#tools/harness/}"
                where="tools/harness"
                ;;
        esac
        if [ ! -f "$base/$rel" ]; then
            printf 'FAIL  ANCHOR MISSING  %s :: %s (no such file under %s)\n' "$script" "$file" "$where"
            bad=1
            continue
        fi
        oldifs="$IFS"; IFS=','
        for sym in $syms; do
            IFS="$oldifs"
            sym="$(printf '%s' "$sym" | tr -d ' \t')"
            [ -n "$sym" ] || { IFS=','; continue; }
            # WORD boundaries, not a substring: renaming PaintActionBorder to
            # PaintActionBorderX must read as ANCHOR MISSING, not as a hit. Dots
            # are escaped so `GoldGraph.Scale` cannot match `GoldGraphXScale`.
            pat="$(printf '%s' "$sym" | sed 's/[.]/\\./g')"
            if ! grep -qE "\\b${pat}\\b" "$base/$rel"; then
                printf 'FAIL  ANCHOR MISSING  %s :: %s: %s (the symbol the mutants patch is gone)\n' \
                    "$script" "$file" "$sym"
                bad=1
            fi
            IFS=','
        done
        IFS="$oldifs"
    done < <(sed -n 's/^-- anchors:[[:space:]]*//p' "$HERE/$script")
    if [ "$n" = 0 ]; then
        printf 'FAIL  ANCHOR HEADER MISSING  %s :: add "-- anchors: <file>: <symbol>" to its header\n' "$script"
        bad=1
    fi
    return "$bad"
}

# ------------------------------------------------------------- summary parsing
# echoes "caught survived invalid total"; returns 1 when there is no summary.
parse_summary() {
    local out="$1" summ leg c t s i tri
    summ="$(printf '%s\n' "$out" | sed -n \
        's/.*caught=\([0-9][0-9]*\) survived=\([0-9][0-9]*\) invalid=\([0-9][0-9]*\) of \([0-9][0-9]*\).*/\1 \2 \3 \4/p' \
        | tail -1)"
    if [ -n "$summ" ]; then printf '%s\n' "$summ"; return 0; fi
    leg="$(printf '%s\n' "$out" | sed -n 's/^caught \([0-9][0-9]*\) of \([0-9][0-9]*\).*/\1 \2/p' | tail -1)"
    if [ -n "$leg" ]; then
        c="${leg%% *}"; t="${leg##* }"
        # QM-083's dialect names both counts itself:
        #     caught 8 of 8, invalid 0, not-caught 0
        tri="$(printf '%s\n' "$out" | sed -n \
            's/.*invalid \([0-9][0-9]*\), *not-caught \([0-9][0-9]*\).*/\1 \2/p' | tail -1)"
        if [ -n "$tri" ]; then
            i="${tri%% *}"; s="${tri##* }"
        else
            s="$(printf '%s\n' "$out" | grep -cE '(^|[[:space:]])SURVIVED')"
            i="$(printf '%s\n' "$out" | grep -cE '(^|[[:space:]])(INVALID|APPLY FAILED|SUITE-DID-NOT-RUN|RUN-ERROR)([[:space:]:]|$)')"
        fi
        printf '%s %s %s %s\n' "$c" "$s" "$i" "$t"
        return 0
    fi
    return 1
}

fail=0
nscripts=0
tcaught=0
tsurv=0
tinvalid=0

# ------------------------------------------------ no canonical script left out
# A new script that prints the canonical line must be in SCRIPTS, or the sweep
# would quietly stop covering it. Legacy scripts (their own dialect) are counted
# and reported, never silently dropped.
skipped=0
for f in "$HERE"/mutate-*.py; do
    [ -e "$f" ] || continue
    base="$(basename "$f")"
    in_list=0
    for s in "${SCRIPTS[@]}"; do [ "$s" = "$base" ] && in_list=1; done
    [ "$in_list" = 1 ] && continue
    if grep -q 'caught=%d survived=%d invalid=%d of %d' "$f"; then
        printf 'FAIL  UNREGISTERED  %s prints the canonical summary but is not in this sweep -- add it to SCRIPTS\n' "$base"
        fail=1
    else
        skipped=$((skipped + 1))
    fi
done

# 2026-12-05: PARALLEL. ~500 mutants, each one copy of the tree + one 2-3 s suite run, strictly one after another,
# was a 55 minute release gate on a 16-core machine. Three phases:
#   1. anchors (cheap) -- sequential, prints as before;
#   2. the scripts run JOBS at a time, EACH with its OWN QM_MUT root and its own output / exit-code file. Two scripts
#      sharing one scratch root delete each other's copies mid-run (the storm of APPLY FAILED noted above), so a
#      script never shares a root; nothing else is shared (QM_SRC / QM_HARNESS are read-only);
#   3. scoring, in the ORIGINAL order, with the unchanged scoring code below -- the output reads the same and a
#      result can never be attributed to the wrong script (files are keyed by queue index, not by arrival order).
# MUTATIONS_JOBS=1 is the old serial sweep. Default 8 (the machine has 16 cores; the gate's other steps need some).
JOBS="${MUTATIONS_JOBS:-8}"
case "$JOBS" in ''|*[!0-9]*|0) JOBS=1 ;; esac

QUEUE=()
for script in "${RUN[@]}"; do
    nscripts=$((nscripts + 1))
    if ! check_anchors "$script"; then
        fail=1
        printf 'skip  %-26s not run: the anchor guard fired first\n' "$script"
        continue
    fi
    QUEUE+=("$script")
done

SWEEP_ROOT="$QM_MUT"
SWEEP_T0=$SECONDS
for idx in "${!QUEUE[@]}"; do
    (
        export QM_MUT="$SWEEP_ROOT/j$idx"
        mkdir -p "$QM_MUT"
        t0=$SECONDS
        python3 "$HERE_W/${QUEUE[$idx]}" > "$SWEEP_ROOT/out.$idx" 2>&1
        echo $? > "$SWEEP_ROOT/rc.$idx"
        echo $((SECONDS - t0)) > "$SWEEP_ROOT/t.$idx"
    ) &
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n || true; done
done
wait

for idx in "${!QUEUE[@]}"; do
    script="${QUEUE[$idx]}"
    out="$(cat "$SWEEP_ROOT/out.$idx" 2>/dev/null)"
    rc="$(cat "$SWEEP_ROOT/rc.$idx" 2>/dev/null)"; rc="${rc:-99}"   # no rc file = the job died: a crash, never a skip
    # A script whose own baseline is red refuses to score (it cannot tell a
    # survivor from a broken check). That is a REFUSAL, not a crash, and the
    # difference matters: a crash needs debugging, a red baseline needs the card
    # fixed. Both are failures, but they are not the same sentence.
    if printf '%s' "$out" | grep -q 'BASELINE IS NOT GREEN'; then
        fail=1
        printf 'FAIL  BASELINE RED  %s -- the unmutated suite is not green, so no mutant can be scored; fix the card first\n' "$script"
        printf '%s\n' "$out" | grep -E '^baseline:' | head -2 | sed 's/^/      /'
        continue
    fi
    if ! nums="$(parse_summary "$out")"; then
        fail=1
        printf 'FAIL  NO SUMMARY  %s (exit=%s) -- a crash must not read as a skip\n' "$script" "$rc"
        printf '%s\n' "$out" | tail -4 | sed 's/^/      /'
        continue
    fi
    set -- $nums
    c="$1"; s="$2"; i="$3"; t="$4"
    tcaught=$((tcaught + c)); tsurv=$((tsurv + s)); tinvalid=$((tinvalid + i))
    printf 'ok    %-26s caught=%s survived=%s invalid=%s of %s  (%ss)\n' "$script" "$c" "$s" "$i" "$t" \
        "$(cat "$SWEEP_ROOT/t.$idx" 2>/dev/null || echo ?)"

    if [ "$i" -gt 0 ]; then
        fail=1
        printf 'FAIL  INVALID MUTANT  %s -- %s of %s could not be applied or run (nothing proven by them):\n' \
            "$script" "$i" "$t"
        printf '%s\n' "$out" | grep -E 'INVALID|APPLY FAILED|SUITE-DID-NOT-RUN|RUN-ERROR' | head -8 | sed 's/^/      /'
    fi
    if [ "$s" -gt 0 ]; then
        fail=1
        printf 'FAIL  SURVIVED  %s -- %s mutant(s) applied and the suite still passed (vacuous check):\n' "$script" "$s"
        printf '%s\n' "$out" | grep '^SURVIVED' | head -8 | sed 's/^/      /'
    fi
    if [ $((c + s + i)) -ne "$t" ]; then
        fail=1
        printf 'FAIL  INCONSISTENT  %s -- caught+survived+invalid=%s but the summary says of %s\n' \
            "$script" "$((c + s + i))" "$t"
    fi
    if [ "$rc" -ne 0 ] && [ "$i" = 0 ] && [ "$s" = 0 ]; then
        fail=1
        printf 'FAIL  BAD EXIT  %s -- exited %s while its summary reads clean\n' "$script" "$rc"
    fi
done

if [ "$fail" != 0 ]; then
    printf 'mutations: %s scripts, caught=%s, survived=%s, invalid=%s -- FAIL\n' \
        "$nscripts" "$tcaught" "$tsurv" "$tinvalid"
    exit 1
fi

if [ "$skipped" -gt 0 ]; then
    printf 'note: %s legacy mutation scripts are outside this sweep (pre-QM-062 summary dialect, not release evidence)\n' "$skipped"
fi
# A run of a subset is not the release gate, and it says so on its last line.
subset=""
[ "$nscripts" = "${#SCRIPTS[@]}" ] || subset=" (SUBSET of ${#SCRIPTS[@]}: not the release gate)"
[ -z "$SELECT_REF" ] || subset=" (FAST tier, SUBSET of ${#SCRIPTS[@]} selected by changes since $SELECT_REF: the full sweep runs async)"
printf 'note: swept %s scripts, %s at a time, in %ss\n' "${#QUEUE[@]}" "$JOBS" "$((SECONDS - SWEEP_T0))"
printf 'mutations: %s scripts%s, caught=%s, survived=0, invalid=0\n' "$nscripts" "$subset" "$tcaught"
exit 0
