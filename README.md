# polar-beeminder

Posts one datapoint per night to a Beeminder goal: **1** if Polar says you
fell asleep by the bedtime cutoff (default 23:30), **0** otherwise, with
the actual sleep time in the comment.

## How days line up

Polar dates a night by the morning you wake up, and only has it after your
watch syncs. So set the Beeminder goal's deadline to **noon** (an "earlybird"
deadline). Beeminder's day *Thursday* then runs from Wednesday noon to Thursday
noon, and Wednesday night's sleep lands in it with daystamp Thursday. The
timer checks every half hour from 05:00 to 11:30.

Every datapoint uses requestid `polarYYYYMMDD`, so reruns are no-ops and a
night that Polar later revises updates the existing datapoint rather than
adding a second one.

## Setup

1. **Beeminder:** create a do-more goal (e.g. `bedtime`, rate 5/week) and set
   its deadline to 12:00 under Settings → Reminders. Copy your auth token
   from <https://www.beeminder.com/api/v1/auth_token.json>.
2. **Polar:** create an AccessLink client at <https://admin.polaraccesslink.com>,
   then run `polar-auth.sh` (instructions inside) to get a token and register
   yourself. Polar's docs disagree about whether tokens expire (they say "never" in one place and show about a year
   in another), so the script prints `expires_in`.
3. **Try it:** `nix run .` with `DRY_RUN=1`, `POLAR_TOKEN_FILE`,
   `BEEMINDER_TOKEN_FILE` and `BEEMINDER_GOAL` set.
4. **NixOS:**

   ```nix
   inputs.polar-beeminder.url = "path:/path/to/polar-beeminder";  # or a git URL
   # ...
   imports = [ inputs.polar-beeminder.nixosModules.default ];
   services.polar-beeminder = {
     enable = true;
     goal = "bedtime";
     polarTokenFile = config.age.secrets.polar-token.path;       # or any root-readable path
     beeminderTokenFile = config.age.secrets.beeminder-token.path;
   };
   ```

   Check it with `systemctl start polar-beeminder && journalctl -u polar-beeminder`.

## Options

| env var / module option | default | meaning |
|---|---|---|
| `BEDTIME` / `bedtime` | `23:30` | latest sleep start that counts; before noon means after midnight |
| `LOOKBACK_DAYS` / `lookbackDays` | `3` | ignore nights older than this |
| `BEEMINDER_USER` / `user` | `me` | Beeminder username |
| `DRY_RUN` | unset | log instead of posting |
| — / `onCalendar` | `*-*-* 05..11:00,30:00` | when the timer fires |

Bedtime is judged in the UTC offset the watch recorded, so when you travel it
uses local time where you slept.

## Development

`nix develop` has GHC, cabal and tilia. `git config core.hooksPath .githooks`
has each commit checked for formatting; `tilia inplace` formats.
