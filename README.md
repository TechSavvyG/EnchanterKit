# Enchanter Kit

A World of Warcraft addon for enchanters: Trade and yell ads, customers and what they asked for, a customer window
with click-to-enchant in trades, demand learning, where to get unknown recipes, and a chat room with other enchanters.
`/eb` opens it.

- Download: https://www.curseforge.com/wow/addons (search "Enchanter Kit")
- In-game folder name: `EnchantBroker`
- License: GPL-3.0-or-later (see LICENSE.txt and CREDITS.txt)

## Releasing

1. Raise `## Version:` in `EnchantBroker.toc`.
2. Commit, then tag with the same number and push the tag:
   `git tag v1.7` then `git push origin main --tags`
3. GitHub builds the zip and uploads it to CurseForge. A tag like `v1.7-beta` uploads as a beta file.
