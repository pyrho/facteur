# hated-wow-mcp: what it answered (QM-005)

Server: `hated-wow-mcp` 0.8.1 (npx cache `...\npm-cache\_npx\e602cab1aa3ace43`), profile entry `hated-wow`
(`config.yaml`, backup `config.yaml.bak-mcp`). 27 tools. Target client: WoW Forever, interface 16001,
installed build `1.60.1.71139` (`.build.info`, product `wowf`).

Provenance of every answer below:
- **API index** (`wow_api_search`, `wow_api_diff`, `wow_api_type_search`, `wow_lua_lint`): bundled
  `data/api-forever.json`, generated from Blizzard's API docs + Ketho's resource lists. Community mirror.
- **UI source** (`wow_ui_grep`, `wow_ui_read_file`, `wow_ui_template_search`): `Gethe/wow-ui-source@forever`,
  HEAD `d9c22e32cb24`, commit message `1.60.1 (71139)`: same build as the installed client. It is a
  mirror of Blizzard's shipped FrameXML, not read off this PC's install.
- Nothing here was run in game. Behaviour claims drawn from reading source are marked *(source-read)*.

## 1. Session proof (step 1)

`hermes mcp list`:

    hated-wow   C:\Users\black\AppData\Lo...   all   enabled

The 27 tools are registered in the session as `mcp__hated_wow__*`. Raw call,
`wow_api_search {query:"SetSendMailMoney", flavor:"forever"}`:

    1 result(s) for "SetSendMailMoney" in WoW Forever (Camelot):

    SetSendMailMoney()
      system: Legacy (undocumented global)
      This global exists in this client but Blizzard publishes no generated
      signature for it. Check warcraft.wiki.gg for community documentation.

`wow_api_stats`: `WoW Forever (Camelot) index: Gethe/wow-ui-source@forever, 6624 functions, 1817 events,
1759 tables, 7092 globals, 1785 cvars`.

## 2. Sync (step 2): the verbs on the card were half right

`npx hated-wow-mcp --help` does not print help; it starts the stdio server. Real help is
`npx -y hated-wow-mcp sync --help`:

    Usage: npx -y hated-wow-mcp sync <api|ui-source|game-data|model-data|all> [-- <args>]

| Command | Result here |
|---|---|
| `npx -y hated-wow-mcp sync api -- forever` | **Exit 1, by design.** "The API index ships inside the package, so there is nothing to sync here." `sync api` only runs from a git checkout and would write into the package dir, so an install refuses. The Forever API index is already bundled (`data/api-forever.json`, 6624 functions). Newer index = upgrade the package. |
| `npx -y hated-wow-mcp sync ui-source -- forever` | **Exit 0.** Shallow clone of `Gethe/wow-ui-source` branch `forever`, indexed: `{"files":4492,"packages":349,"templates":4350,"mixins":3753,"mixinMethods":29983,"globalStrings":345,"cvars":525}`. Written to `C:\Users\black\AppData\Local\hated-wow-mcp\Cache\` (`uisource\forever`, `uisource-index.json`). Needs `git` on PATH and network. |
| `npx -y hated-wow-mcp sync game-data -- forever` | **Not run** (not on the card). Builds the FileDataID listfile + Forever atlas index (~17 MB, wago.tools may 403). `wow_data_status` currently reports `File index: NOT BUILT`, `Atlas index: NOT BUILT`. Run it before any `wow_file_search` / `wow_icon_search` / `wow_atlas_search` card. |

Before the ui-source sync the cache dir did not exist, so every `wow_ui_*` tool had nothing to read. The
ui-source tools worked in the same session right after the sync with no restart.

## 3. Lint (step 3)

Output: `notes/lint-forever.txt` (all 13 files under `src/Quartermaster`, flavor `forever`).
**0 errors, 0 warnings, 15 notes**: 9 files clean; 13x `global-frame-name` (named frames:
Gold.lua 2, Main.lua 6, Minimap.lua 1, Settings.lua 4) and 2x `onupdate-string-alloc` (Minimap.lua:81, :88).

Positive control (so "clean" is not vacuous), inline lint on a bad snippet, flavor forever:
`GetSpellInfo` -> `api/moved-to-namespace` (use `C_Spell.GetSpellInfo`); `TotallyMadeUpApi` -> `api/unknown`;
`RegisterEvent("NOT_A_REAL_EVENT")` -> `event/unknown`. `SetSendMailMoney(100)`,
`Enum.BagIndex.ReagentBag`, `C_Container.GetContainerNumSlots(0)` passed.

Blind spot: Mail.lua reaches the mail APIs through `rawget(_G, "...")` and `ns.Call("...")`, which a
lexer cannot follow. "Mail.lua: no issues" says nothing about those calls. The four answers below do.

**Path confinement trap.** In-session `wow_lua_lint {path: "C:/.../Core.lua"}` is refused:
`resolves outside the configured addon folder (C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns)`.
With `WOW_ADDON_PATH` unset the server picks the first install it finds, which is the empty **retail**
folder, not `_forever_`. Workaround, no config change: `node tools/mcp-lint.js` starts its own server
process with `WOW_ADDON_PATH=<repo>\src` and writes `notes/lint-forever.txt`. (Inline `code:` also works.)

## 4. The four questions (step 4)

### 4a. `SetSendMailMoney(money)`: exists, takes copper, but it is NOT how the stock UI sends money

Exists on Forever: `wow_api_diff SetSendMailMoney` ->
`Retail (Midnight) callable as a global / Mists of Pandaria Classic callable as a global /
Classic Era / Anniversary callable as a global / WoW Forever (Camelot) callable as a global`.
Companion getter `GetSendMailMoney()` also exists (`wow_api_search SendMailMoney`).

Signature: **the API index has none** ("Legacy (undocumented global)"), so it cannot confirm "copper".
Blizzard's own Forever source does, `Blizzard_MailFrame/MailFrame.lua:1256-1274`:

    function SendMailButtonMixin:OnClick()
        self:Disable();
        local copper = MoneyInputFrame_GetCopper(SendMailMoney);
        SetSendMailCOD(0);
        SetSendMailMoney(0);
        if ( SendMailSendMoneyButton:GetChecked() ) then
            -- Send Money
            if ( copper > 0 ) then
                -- Confirmation is now done through the secure transfer system
                SetSendMailMoney(copper)
            end
        else
            -- Send C.O.D.
            if ( copper > 0 ) then SetSendMailCOD(copper); end
        end
        SendMailFrame_SendMail();
    end

Answer: argument is **copper** (`copper` comes from `MoneyInputFrame_GetCopper`).

**Correction.** `Logic/Mail.lua` ~L220 calls this "Preferred: the client's own setter" and only falls back
to the money boxes. *(source-read)* The stock Send button zeroes it (`SetSendMailMoney(0)`) and rebuilds it
from the `SendMailMoney` input frame, and only when `SendMailSendMoneyButton` (the "Send Money" radio, id 1;
`SendMailCODButton` is id 2) is checked. So a value pushed with `SetSendMailMoney` by the addon is
discarded the moment he presses Send. The path that survives is the input frame:
`MoneyInputFrame_SetCopper(SendMailMoney, copper)` (Blizzard does exactly this at `MailFrame.lua:1489`;
function defined `Blizzard_MoneyFrame/Mainline/MoneyInputFrame.lua:53`) with the radio set to Send Money.
Frames the current fallback uses do exist: `SendMailMoney` inherits `MoneyInputFrameTemplate`, whose edit
boxes are `$parentGold` / `$parentSilver` / `$parentCopper` (parentKeys `gold`/`silver`/`copper`), i.e.
`SendMailMoneyGold` etc. Not reproduced in game; to check, at a mailbox:
`/run SetSendMailMoney(12345) print(GetSendMailMoney(), SendMailMoneyGold:GetText())` shows the setter
stores 12345 while the visible boxes stay empty.

### 4b. `ClickSendMailItemButton(index)`: exists, frame name is right (1-16 exist, 12 usable)

`wow_api_diff ClickSendMailItemButton`: callable as a global on all four clients incl. Forever. No
signature in the index. Blizzard usage, `MailFrame.lua:1494-1500`:

    function SendMailAttachmentButton_OnClick(self, button)
        ClickSendMailItemButton(self:GetID(), button == "RightButton");
    end
    function SendMailAttachmentButton_OnDropAny()
        ClickSendMailItemButton();
    end

So: `ClickSendMailItemButton(slot, removeItem)`; `removeItem=true` (right-click) takes the item back;
`ClickSendMailItemButton()` with no args drops the cursor item into the first free slot. The addon's
`ClickSendMailItemButton(i)` with an item on the cursor matches the left-click path. Correct as written.

Frame: `MailFrame.xml:176` defines `<Button name="SendMailAttachment" parentArray="SendMailAttachments"
virtual="true">`: **a template, not a frame**. The real frames are `SendMailAttachment1` ... `SendMailAttachment16`
(`MailFrame.xml:728-743`, `id="1".."16"`, also `SendMailFrame.SendMailAttachments[i]`). `MailFrame.lua:3-7`:
`ATTACHMENTS_MAX = 16`, **`ATTACHMENTS_MAX_SEND = 12`**, `ATTACHMENTS_MAX_RECEIVE = 16`; `SendMailFrame_Update`
loops `1..ATTACHMENTS_MAX_SEND` and hides the rest. `Mail.ATTACHMENTS = ATTACHMENTS_MAX_SEND or 12`: correct.
The `_G["SendMailAttachment"..i]` fallback is valid for i = 1..12. (`:Click()` on it runs the same
`OnClick` -> `ClickSendMailItemButton(id, false)`.)

### 4c. "`UIPanelScrollFrameTemplate` needs a NAMED parent for `$parent`": false for the code that matters

The claim lives in `UI/Main.lua:12-13`. `wow_ui_template_search UIPanelScrollFrameTemplate` (forever):

    <ScrollFrame name="UIPanelScrollFrameTemplate" virtual="true">
        defined:  Interface/AddOns/Blizzard_SharedXML/SecureScrollTemplates.xml:44
        inherits: UIPanelScrollFrameCodeTemplate

`SecureScrollTemplates.xml:44-53`: the child is `<Slider name="$parentScrollBar" inherits="UIPanelScrollBarTemplate"
parentKey="ScrollBar">`, and the bar's buttons carry `name="$parentScrollUpButton" parentKey="ScrollUpButton"`.
The template's own Lua, `SecureScrollTemplates.lua`, resolves the bar by key first and by global name only as
a fallback:

    27  function UIPanelScrollFrame_OnLoad(self)
    28      local scrollbar = self.ScrollBar or envTable[self:GetName().."ScrollBar"];
    55  scrollBar = scrollBar or self.ScrollBar or envTable[self:GetName() .. "ScrollBar"];   (OnMouseWheel)
    65  local name = self:GetName();   (ScrollFrame_OnScrollRangeChanged)
    66  local scrollbar = self.ScrollBar or envTable[name.."ScrollBar"];
    149 function FauxScrollFrame_GetChildFrames(frame)
    150     local frameName = frame:GetName(); if frameName then ...   (nil-name safe)

Every lookup is `self.ScrollBar or <by-name>`, and `parentKey="ScrollBar"` always sets `self.ScrollBar`, so an
anonymous parent never reaches the `GetName()..` branch. **A name is not required; use `frame.ScrollBar`,
`.ScrollUpButton`, `.ScrollDownButton`, `.ThumbTexture`.** In any case `Main.lua:650` names its scroll frame
`QuartermasterScrollFrame`, so the claim was never load-bearing here. *Unverified:* what global name the engine gives a
`$parent...` child of an anonymous frame. The source cannot show engine behaviour, and keyed access makes it irrelevant.
Cleanup suggestion: in `StyleScrollBar` (Main.lua:481-483) read `sf.ScrollBar` first and `_G[name.."ScrollBar"]`
second, and reword the header comment. The whole `SecureScrollTemplates.xml` is tagged deprecated
("All templates in this file are deprecated ... instead convert to ... the ScrollBox API"); it still loads.

### 4d. `GetInboxHeaderInfo(index)`: sender is the 3rd return, our usage is right

`wow_api_search GetInboxHeaderInfo` (forever): "Legacy (undocumented global)", no signature. Order from Blizzard's
own call sites, `MailFrame.lua:340` (full list) and `:583` / `:766` (named 10-12):

    packageIcon, stationeryIcon, sender, subject, money, CODAmount, daysLeft, itemCount, wasRead,
    wasReturned, textCreated, canReply, isGM, firstItemQuantity, firstItemLink = GetInboxHeaderInfo(index)

1 packageIcon, 2 stationeryIcon, **3 sender**, 4 subject, 5 money, 6 CODAmount, 7 daysLeft, 8 itemCount,
9 wasRead, 10 wasReturned, 11 textCreated, 12 canReply, 13 isGM, 14 firstItemQuantity, 15 firstItemLink.
(L340 names 10/11 `x, y`; L583 names them `wasReturned, textCreated`.) `UI/Main.lua:965`
`local _, _, sender = ns.Call("GetInboxHeaderInfo", i)` is correct. Blizzard itself guards `not sender` (L768), and
the addon does `type(sender) == "string"`.

### 4e. Bonus, `Enum.BagIndex.ReagentBag`: exists, = 5

`wow_api_type_search ReagentBag` (forever): `BagIndex [Enumeration] ... Backpack = 0, Bag_1..Bag_4 = 1..4,
ReagentBag = 5, CharacterBankTab_1..9 = 6..14, AccountBankTab_1..9 = 15..23, Keyring = -1, Characterbanktab = -2,
Accountbanktab = -3`. `Scan.lua:19` guards and appends it: right. Do not read the `AccountBankTab_*`
members as a feature: Forever ships no account bank (per the BetterBags / WarbankValue Forever release notes, not re-checked in this
card); the enum only declares it. Also confirmed for Scan.lua: `C_Container.GetContainerItemInfo` returns `ContainerItemInfo`
with `isLocked: bool` (so the `data.isLocked` test is right; `data.locked` is dead code).

## 5. What we guessed wrong, in one list

| Guess | Verdict |
|---|---|
| `SetSendMailMoney` is the preferred way to put gold on the mail | Wrong in practice *(source-read)*: the stock Send button resets it from the money input frame. Use `MoneyInputFrame_SetCopper(SendMailMoney, c)` + the Send Money radio. |
| `SetSendMailMoney` takes copper | Right (index has no signature; source confirms). |
| `ClickSendMailItemButton(i)` + `SendMailAttachment<i>` | Right. `SendMailAttachment` alone is a template. Sendable slots 1-12 not 16. |
| UIPanelScrollFrameTemplate needs a named parent | Wrong. `parentKey="ScrollBar"`; Blizzard's code reads `self.ScrollBar` first. |
| `GetInboxHeaderInfo` sender = 3rd | Right. |
| `Enum.BagIndex.ReagentBag` = 5 | Right. |
| (tooling) "`sync api -- forever` must be run" | Not possible on an npx install; the Forever API index is bundled. |

Suggested follow-up card (not done here, src untouched): Mail.lua money path to `MoneyInputFrame_SetCopper` + radio,
plus the Main.lua comment/`StyleScrollBar` order fix. Verify the mail money point in game with one 1-copper mail to an alt.

## 6. Tool pitfalls to remember (they cost me a round-trip each)

- **Default flavor is retail.** Without `flavor`, calls answer for `Retail (Midnight)`
  (`wow_api_search {query:"SetSendMailMoney"}` -> `... in Retail (Midnight)`). Always pass `flavor: "forever"`, or set
  `WOW_DEFAULT_FLAVOR=forever` in the server's `env:` (not applied here; needs a Hermes restart).
- `wow_lua_lint path=` is confined to the auto-detected **retail** AddOns folder; see section 3.
- "No signature" in `wow_api_search` means the global exists but is undocumented; read the call sites with
  `wow_ui_grep {pattern, flavor:"forever", context:3}`.
- The cache lives outside the package (`%LOCALAPPDATA%\hated-wow-mcp\Cache`); nothing is written inside the
  npx package dir. `sync api` is the one verb that would, and it refuses on an install.

## 7. Re-run commands

    # PATH needs the Hermes npm + node dirs (Windows, git-bash):
    export PATH="/c/Users/black/AppData/Local/hermes/tools/npm-12.2.2-win32-x64:/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"

    npx -y hated-wow-mcp sync --help                      # real verbs
    npx -y hated-wow-mcp sync ui-source -- forever        # UI source + index (fast-forwards if present)
    npx -y hated-wow-mcp sync game-data -- forever        # FileDataIDs + atlas (optional, not yet built)
    npx -y hated-wow-mcp sync all                         # everything that applies to an install
    node tools/mcp-lint.js                                # lint src/Quartermaster -> notes/lint-forever.txt

After a game patch: re-run the `ui-source` sync, then compare `git -C %LOCALAPPDATA%\hated-wow-mcp\Cache\uisource\forever
log -1` against `.build.info` (`1.60.1.71139` today). The API index only updates by upgrading the package
(`npm install hated-wow-mcp@latest`, then restart Hermes).
