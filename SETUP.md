# First-time setup walkthrough

Run these in Terminal, one at a time, from this directory:

    cd ~/Documents/claude/ios-ipa-builder

## 0. A GitHub account

If you don't have one, sign up at https://github.com/signup first. Free is fine.

## 1. Install GitHub's CLI

    brew install gh

Takes a couple of minutes. It avoids SSH keys and access tokens entirely.

## 2. Log in

    gh auth login

Answer the prompts:

  - Where do you use GitHub?      -> GitHub.com
  - Preferred protocol?           -> HTTPS
  - Authenticate Git with your GitHub credentials? -> Yes
  - How would you like to authenticate? -> Login with a web browser

It prints a one-time code like ABCD-1234. Copy it, press Enter, and your
browser opens. Paste the code, click Authorize. Back in Terminal you should
see "Logged in as YOUR_USERNAME".

## 3. Tell git who you are

Replace with your real name (used to label your commits):

    git config --global user.name "Sajal Basu"

Your commit email is already set to sajalb@gmail.com. For GitHub to link
commits to your account, that address should be registered on it (Settings ->
Emails). To use a different one:

    git config --global user.email "you@example.com"

## 4. Create the local repository

    git init -b main

Then stage every file and record the first commit:

    git add -A
    git commit -m "Initial iOS build pipeline"

Check what you committed:

    git log --stat

## 5. Create the GitHub repo and push

One command creates it remotely, links it, and uploads:

    gh repo create ios-ipa-builder --private --source=. --push

Private keeps the code to yourself. Note the free-tier budget: macOS runners
bill at 10x, so 2,000 free minutes is ~200 macOS minutes, roughly 50 builds a
month. Swap --private for --public for unmetered builds.

## 6. Watch the build

The push already started it.

    gh run watch

Live progress until it finishes. Expect about 4 minutes. A green checkmark
means success; if it fails, see the troubleshooting section below.

## 7. Download the IPA

    gh run download --name App-unsigned-ipa

Drops App-unsigned.ipa into the current directory. Confirm it:

    ls -lh App-unsigned.ipa

## 8. Install on the iPhone

Download Sideloadly from https://sideloadly.io (the macOS build runs on
Monterey). Plug in the phone, unlock it, tap Trust if asked. Drag
App-unsigned.ipa into Sideloadly, enter your Apple ID, click Start.

On the phone: Settings -> General -> VPN & Device Management -> trust the
developer profile. Then launch the app.

With a paid developer account the install stays valid for one year.

## Making changes later

After I edit the code, you push again:

    git add -A && git commit -m "Describe the change" && git push

That triggers a fresh build. Then repeat steps 6 and 7.

To rebuild without changing code, use the Actions tab's "Run workflow" button,
or:

    gh workflow run build-ipa.yml

## Troubleshooting

See which step failed:

    gh run view --log-failed

Confirm you're logged in:

    gh auth status

List your recent builds and their status:

    gh run list

If `brew install gh` fails, your Homebrew may be stale: run `brew update`
first, then retry.
