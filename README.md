# streamdeck

The script runs on windows with Bun.

How to install Bun:

```sh
powershell -c "irm bun.sh/install.ps1|iex"

# and then restart the terminal :) 
```

To run:

```bash
bun run streamdeck-audio-updater.ts list-devices
bun run streamdeck-audio-updater.ts update --outputA <ID> --outputB <ID> [options]
```


Options:
  - `--profile <pattern>` - Filter profiles by name (wildcard supported, default: *)
  - `--path <path>` - Path to ProfilesV2 folder
  - `--preview` - Dry run, do not write changes

This project was created using `bun init` in bun v1.3.3. [Bun](https://bun.com) is a fast all-in-one JavaScript runtime.
