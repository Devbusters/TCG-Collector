# TCG Collector

A native macOS app for cataloguing trading card game collections, starting with Magic: The Gathering. Search every printed card, with its rules text and rulings, even offline. Add the ones you own to your collection, then search, sort, filter, edit, import and export it, and see what it's worth. Build decks and see which cards you're missing.

## Build

Needs macOS 15 or later and Swift 6 (Xcode or its command line tools).

- Run it: `swift run`
- Test it: `bash scripts/test.sh`
- Build the DMG, with today's card data, into `dist/`, with the app beside it to try without installing: `bash scripts/build-dmg.sh 0.1.0`

The icon is drawn by `scripts/make-icon.swift`. After changing it, run `swift scripts/make-icon.swift` to update `Resources/AppIcon.icns`.

## Card data

Card data comes from [Scryfall](https://scryfall.com/docs/api) and comes with the app, so everything but pictures works offline from the first launch. Updates are saved as `catalogue.sqlite` in `~/Library/Application Support/TCG Collector/`, and the app uses whichever is newer. That file can be deleted at any time.

The data isn't in this repository. `build-dmg.sh` gets it from Scryfall and keeps it in `.build/catalogue` for a day, with a table of card IDs from MTGJSON that past prices need. An app started with `swift run` has neither, so it offers to download the cards and can't fill in past prices.

TCG Collector isn't produced or endorsed by Scryfall, MTGJSON or Wizards of the Coast. The licences of what the app includes are in `Resources/Licences.txt`.

Prices are Scryfall's daily estimates, saved with the catalogue. They come from Cardmarket and TCGplayer, and don't allow for condition or language.

⌘U gets the latest cards and prices. The app offers an update when they're over a week old, and Settings can turn on a daily one. Your collection isn't touched.

## Search

On All Cards and in the collection, type words to search as before, or filters in the style of [Scryfall's syntax](https://scryfall.com/docs/syntax), such as `t:goblin c:r (eur<1 or is:foil) -o:haste` or `legal:modern`. The **?** beside the search lists them. Anything the app doesn't know is pointed out and left out of the search.

- All Cards lists one printing of each card. Add `unique:prints` for all of them, or lock a set. `is:owned` finds cards you have.
- In the collection, filters look at your own copies, so `is:foil` means your copy is foil. It also has `place:`, `lang:`, `cond:`, `qty`, `paid` and `note:`.
- `eur` and `usd` use the nonfoil price of a printing if it has one, or else the foil or etched one.

Results are close to Scryfall's but can differ by a few cards, and Scryfall has more filters. The code is in `Sources/CatalogueKit/Search*.swift`.

## Card details

⌘I or a double-click opens a card on any screen. To add one from All Cards, select it and press Return, or right-click it. It shows the current official rules text, which can differ from what's printed, with the formats it's legal in, its rulings, prices and every printing. The symbols are the app's own drawings.

A card with two sides has a button in the middle while you point at it, in every grid, which turns it over.

## Finance

⇧⌘F shows which prices rose or fell the most over 1, 7, 30 or 90 days, for your collection or for every card, by percentage or by amount. Each list has up to 50 cards, foil and nonfoil apart. Double-click one for its chart.

It works from the price history below. Two kinds of price are left out, because they'd fill the lists with changes that never happened: cards that Scryfall and MTGJSON disagree on by more than 5% on the same day, when the two days come from different sources, and prices of 0.02 or less, which Cardmarket often shows when nobody is selling a card.

## Price history

Each update also adds that day's prices, for every card, to `prices.sqlite` in the same folder. Scryfall only gives today's prices, so days without an update are missing at first.

The last 90 days can be filled in from [MTGJSON](https://mtgjson.com), whose prices also come from Cardmarket and TCGplayer. **Add the Last 90 Days** in a card's prices does it for every card, and so does **Add Missing Days** in Settings. After that, or if you never do it, an update also fills in days that are missing. It downloads about 50 MB, and you can keep using the app meanwhile. Prices your Mac recorded itself are never changed, and days MTGJSON lacks stay missing.

Older days **can't be downloaded again**, so keep the file.

Only changes are saved, and nothing is deleted. The first 90 days take about 80 MB, and a year of daily updates about 200 MB. The format is described in `Sources/CatalogueKit/PriceHistory.swift`.

Card details show this as a chart, one finish at a time, with a dashed line for what you paid. Days without prices are left as gaps. It needs at least two recorded days.

## Your collection

Your cards are in `~/Library/Application Support/TCG Collector/collection.sqlite`. The app copies it to the `Backups` folder beside it on each day it changes, and keeps the last 30 copies. Before a new version changes how the collection is stored, it also saves a `before-upgrade` copy there, which it never deletes. Earlier versions can't open an upgraded collection. To go back to one, quit the app and put the copy in place of `collection.sqlite`, with that name. Card images are in `Images` and are downloaded again if deleted.

## Import

⇧⌘I imports a CSV file from ManaBox, Moxfield, this app, or another app with similar columns. Cards are found by Scryfall ID, then set and number, then set and name. A preview lists every line that can't be imported and why, and nothing is saved until you confirm.

If there are already cards in the app, it asks whether to keep or replace them. It first saves a `before-import` copy in `Backups`, which it never deletes. ⌘Z undoes the whole import until you quit.

American conditions become the nearest one on Cardmarket's scale: Lightly Played is Excellent, Moderately Played is Good, Heavily Played is Played and Damaged is Poor. The binder or box, such as ManaBox's `Binder Name`, becomes the card's place. A ManaBox `.backup` file can't be read, so export a CSV instead.

## Price paid

You can record what you paid for a card, on the All Cards screen or in the collection's side panel. An arrow then shows how that compares with today's price, in the currency you paid in. Copies bought at different prices are separate entries.

## Places

A card can have a place, such as a binder or a box. Choose it for new cards on All Cards, or change it for one or many cards in the collection's side panel, where **New Place…** makes one. The collection can be filtered by place, and the pencil beside that filter renames it. Copies in different places are separate entries. A place exists as long as it has cards.

## Decks

**New Deck…** starts empty, or from a pasted list or text file. It reads the formats of MTG Arena, Moxfield, ManaBox and most deck sites, and lists every line it can't find a card for.

Each card shows how many copies you have, in any printing, and where they are. The main deck gets your copies before the sideboard, and the maybeboard isn't counted. **Leave out cards in other decks** doesn't count copies that your other decks need. **List Missing Cards** gives the rest to a shop, as for sets, using the cheapest printing for the price.

Choosing a format points out cards that aren't legal in it, or have too many copies. It doesn't check the deck's size or a commander's colours.

Each deck's picture is the art of its commander, or else of a card that stands out. To choose another, use **Use as the Deck's Picture** in the **…** menu beside a card.

Decks are saved with your collection and are in its backups, but not in its CSV export.

## Sets

**Collection > Sets** shows how much of each set you have. It counts every printing, including showcase and borderless versions; **Unique cards only** counts each different card once. Foil and nonfoil copies of a printing count as one. Every set is listed unless you hide the ones you have no cards from.

Inside a set, **List Missing Cards** shows what they cost and copies them as text for Cardmarket's "Add Deck List" or CardTrader's "Paste Text". Check the result there: neither site can be relied on to match every version.

## Keyboard

⌘N shows All Cards, where you add them, ⌘B the collection, ⇧⌘D the decks and ⇧⌘F the finance screen. ⌘I shows the selected card's details. ⌘U gets the latest prices, ⌘E exports the collection as a CSV file, ⇧⌘I imports one, and ⌘, opens Settings. ⌘+ and ⌘- make cards bigger or smaller, like the slider below them, and ⌘0 puts them back. In the collection, ⌘A selects every card shown, and ⌘Z undoes the last change.

On the All Cards screen:

| Keys | What they do |
|---|---|
| Return | add the selected card |
| Arrow keys | pick a card from the list |
| Esc | clear the search |
| ⌘L | lock the set you typed or selected, or unlock it |
| ⌘1 to ⌘7 | condition for new cards, Mint to Poor |
| ⌘F, ⌘G | next finish, next language for new cards |
| ⌥ with any of those ⌘ number, F or G keys | correct the last card instead |
| ⌥⌘P | set the price paid for the last card |
| ⌘D | add another copy of the last card |
| ⌘Z | undo the last card |

## Releases

Nothing is built automatically. To publish a version:

1. Tag the commit and push the tag: `git tag v0.2.0 && git push origin v0.2.0`
2. On GitHub, open **Actions > Release** and choose **Run workflow**.

The workflow tests and builds the newest version tag, then publishes a release with its DMG. It stops if that tag is already released.

The app is for Apple silicon and isn't notarized, so macOS blocks a downloaded copy the first time. Try to open it once, then choose **Open Anyway** in System Settings > Privacy & Security.
