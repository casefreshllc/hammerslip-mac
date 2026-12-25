# HammerSlip for Mac

HammerSlip prints a label with the buyer's Whatnot username for every paid sale in your live show, so you know whose package each item goes in.

This is the native Mac version, written in Swift. It does everything the [original HammerSlip](https://github.com/casefreshllc/whatnot-label-printer-free) does, and runs on Apple Silicon and Intel Macs (macOS 13 Ventura or newer).

## What it does

- Connects to your Whatnot account with a personal access token, and checks your orders about once a second.
- Prints a label only once the payment goes through. Declined payments are listed and never printed.
- **Print Every Sale**, or just one label per buyer per show.
- **Giveaways**: Always Print, Never Print, or Only if first label.
- Every Brother QL label size (plus 4" × 6"), portrait or landscape, with a live preview. The username is sized to fill the label.
- An optional bottom line on every label (for example your channel name).
- Reprint any sale with a double-click, or print any name by hand.
- A sales log for every show, and a copy of every label printed.
- **Pop out chat**: your Whatnot show's chat in its own window, like Twitch's pop-out chat. It can stay on top of other windows, shows what each buyer has bought next to their name, highlights messages that mention you, and right-clicking a name prints a label or starts a reply. Sign in to Whatnot in it once to chat.

## Install

1. Download the newest `.dmg` from [Releases](https://github.com/casefreshllc/hammerslip-mac/releases).
2. Open it and drag **HammerSlip Swift** into Applications.
3. The first time, macOS may say it can't check the app (it isn't from the App Store). Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. Click **Whatnot API…** and paste your Whatnot token. If the original HammerSlip is already connected on this Mac, its token is used automatically.

Your files (settings, sales logs, label images) are in **Documents → HammerSlip Swift**.

## License

Free to use, including for your Whatnot business. It may not be sold. See [LICENSE](LICENSE) (MIT with the Commons Clause).
