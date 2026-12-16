# Publishing commands (DO NOT RUN until Andrew approves)

Target account: krossphire (confirm this is the account Andrew wants).
Suggested repo name: college-sports-hub (no repo with this name existed on krossphire as of Dec 16, 2026).
License: Andrew's choice. Add a LICENSE file before publishing if he picks one.

## 1. Create the repo and push (after approval)

    cd /workspace/tidbyt/csh_release
    gh repo create krossphire/college-sports-hub --public --description "Game-day card for any NCAA Division I team on Tidbyt and Pixlet displays" --source . --remote origin
    git push -u origin main

(If gh is not signed in on the publishing machine, create the empty repo in the GitHub web UI, then:
    git remote add origin https://github.com/krossphire/college-sports-hub.git
    git push -u origin main)

## 2. Tag and create the v1.0.0 release (after approval)

    cd /workspace/tidbyt/csh_release
    git tag -a v1.0.0 -m "College Sports Hub v1.0.0"
    git push origin v1.0.0
    git archive --format=zip --prefix=college-sports-hub-1.0.0/ -o /tmp/college-sports-hub-1.0.0.zip v1.0.0
    gh release create v1.0.0 --repo krossphire/college-sports-hub --title "College Sports Hub v1.0.0" --notes-file RELEASE_NOTES.md /tmp/college-sports-hub-1.0.0.zip
