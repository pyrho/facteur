# Model v2 — one number, one owner (QM-201)

This note is the model behind the next step of the addon. It is written for you,
not for the code. Nothing changes in game yet: this first card only builds the
resolver and its tests, and no window or mail path reads it.

## The problem it fixes

On 0.29.33 you hit it live: Facteur said **vendor** for an item, you marked it
**keep**, and the extra stopped going to the bank alt — even though the toon's own
floor said "I want 20 of these and the rest goes home". Your keep did two jobs at
once: it vetoed the sale *and* it switched the floor off.

That happened because five different things all answered "what do I do with these
units": the automatic verdict, your override, the per-toon floor, the account
keep-cap, and the sent-ledger. When two of them disagree, one silently wins.

## The fix: four questions, four owners — and nothing else answers them

**1. How many do I have? — the bags, and only the bags.**
Three numbers stay three numbers: what is in your bags, what already sits on the
bank alt, what is in the mail. They are never added together. Only bag units can
move. What is on the bank alt does not mail anywhere, and what is in the mail is
already on its way — a decision is made on the bags, and the other two are printed
next to it so you can see them.

**2. How many do I want? — your floor for this toon. It is the only quantity rule.**
One number per item, per character, as the STOCK page already sets it. The bank
alt has no floor: it is the sink, so it keeps everything it is given. A floor of
zero is no floor — it holds the item, it does not mean "keep none and mail the
rest".

The account keep-cap (`keepCounts`) is the same rule written a second time. The
resolver does not read it. When the calls are wired, the old store is translated
into the floor on the way in, so nothing you have set today is lost — there is
just one place that decides the number from then on.

**3. What happens to the units I do not want? — your veto, else the automatic call.**
Your override is a **veto on the route, never a quantity**: "keep" means never
sell; "vendor", "auction", "disenchant", "mail", "bank" say exactly where it goes.
With no override, the addon's automatic verdict decides — and if nothing at all is
decided, it holds the item. It never invents a sale or a send.

Four facts beat everything above, including the floor:

- **quest** — it stays. Nothing routes a quest item.
- **equipment set** — never handled, whatever the route or the floor says.
- **bound** — cannot be mailed or auctioned. It can only stay, vendor or be
  disenchanted.
- **conjured** — never mailed.

A gate also retires the floor for that item: the floor's only way to speak is
"mail the extra to the bank", and if the item cannot travel there is nothing for
the floor to say. A bound stack is judged whole, not "keep 20, vendor the rest".

**4. Then the extra — and nothing but the extra.**
You keep the floor, the units above the floor are the surplus, and the route acts
on the surplus only. Never on the whole stack, never on the number you keep.

- Bags over the floor → the surplus goes to the bank alt.
- Bags under the floor → you keep what you have and the shortfall is **named**,
  never faked as a send. Filling that shortfall from the bank or another toon is
  the next card's job.
- The bank mailed this item here → with no floor it stays (a letter is never
  bounced straight back). This is the one thing the sent-ledger owns: it stops a
  letter going home again. It does not overrule a route you named — if you said
  "vendor" on something the bank sent you, it is vendored — and it never decides
  a quantity: with a floor in force the floor wins and only the extra returns.

## The four sentences you will see

| State | Row says |
|---|---|
| Floor kept, nothing over | `Keep 20` |
| Extra over the floor, going home | `Keep 20, mail 12 to Amelia` |
| Nothing kept, everything travels | `Keep 0, send the rest` |
| The bank alt sent it here | `Sent here by Amelia` |

Named routes keep the same shape with their own word: `Keep 20, vendor 12`,
`Keep 20, sell 12`, `Keep 20, disenchant 12`, `Keep 20, bank 12`. A short toon
reads `Keep 5, short 15`. With no bank alt set — or no bank alt on that item —
a row that cannot send says how much it **keeps**: `Keep 20 (no bank alt)`, and
`Keep 32 (no bank alt)` when no floor is set either. The number is always what
stays in your bags, never a zero standing in for "nothing was mailed".

## What is retired

- **`keepCounts` as a second quantity rule inside the resolver.** It may stay on
  disk as the old copy the caller translates from, but the resolver never reads
  it and no second number may compete with the floor.
- **The stacked override.** Your `keep` no longer implies "and stop the floor".
  Keep means never sell; the floor still sends the extra home.
- **"Bank alt" and "sent here by" as special cases of the quantity** — they are
  the sink and the ledger, not a third way to compute how many to keep.
