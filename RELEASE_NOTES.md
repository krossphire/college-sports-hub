# College Sports Hub v1.0.1

Security hardening release. No change to how games are shown.

- The optional NCAA mirror URL must be an `https://` URL on a public host. Plain http, localhost, and private or link-local addresses are ignored.
- The optional macOS push script (`extras/scripts/refresh.sh`) reads its settings file as plain `KEY=VALUE` lines instead of running it as shell code, so team names like Texas A&M and St. John's work quoted or unquoted.
- The script warns if the settings file is readable by others and refuses it if others can write it.
- Error logs now hide the API token as well as the device ID, and the token is only passed to push and delete.
- Sport lists are parsed safely, and unknown sport names are ignored.
- Private file permissions for logs and state files (`umask 077`, launchd `Umask` 63).
- The team-table generator escapes ESPN fields, and debug icons go to a private temporary folder.
- Removed the internal `PUBLISH_COMMANDS.md` note.
- New tests for the push script and the NCAA mirror URL check.

See CHANGELOG.md for details.

## License

Licensed under the Apache License 2.0.
