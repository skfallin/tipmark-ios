# Tipmark Privacy

## In short
Your notes live on your iPhone. Tipmark works without an account, has no servers of its own, and contains no ads and no tools that track what you do. The developer never receives your notes and cannot read them.

Something leaves your phone only when you use one of the features described below, or through iPhone's automatic backup if you keep it on.

## Questions to the AI
To begin with, answers come from Apple's model, which runs on the phone.

In the settings you can choose Anthropic or another OpenAI-compatible service, even one on your home computer, using a key of your own. Before anything is sent for the first time, Tipmark tells you who will receive your notes and asks for permission, separately for each service. You can withdraw it whenever you like in Settings > AI.

While permission is on, every time you ask something the service receives your question, the text you asked about (a selection or the whole note) and, if you selected part of the page, an image of it, including any photos it contains. The request goes from your phone straight to the service, which handles it under its own privacy policy: read it before you agree. Withdrawing permission stops new requests but does not delete what the service has already received.

“Test connection” sends only the key, with no notes.

## Keys for AI services
Keys are kept in this iPhone's keychain. They never end up in your notes, in iCloud or in Tipmark's backups. iOS may keep them even after you delete the app, so if you want them gone, remove them first in Settings > AI.

## iCloud
Syncing is optional. If you turn it on, a copy of your notes goes to your private iCloud storage, run by Apple. If you turn it off that copy stays, and you can delete it from the iPhone's Settings.

## iPhone backup
If you back up your iPhone to iCloud or to a computer, iOS may also include Tipmark's notes and recordings, even the locked ones. This happens even when Tipmark's own sync and backup are off. You manage it in the iPhone's Settings.

## Tipmark backups and exports
If you turn on Tipmark's backup, the app saves the last seven days in the folder you choose. Anyone who can open that folder can read the notes, including those in locked folders. The same goes for files you export, including to Obsidian. If the folder belongs to a cloud service, the files pass through it too.

## Siri and Shortcuts
Siri and Shortcuts can see the titles of your notes, search their text, create documents and export a note when you run the command. The exported file goes wherever your shortcut sends it, including to another app or an outside service. Locked notes and notes in the trash are left out, and if you lock the whole app they see no notes at all. Requests to Siri are covered by Apple's privacy policy.

## Lock and widgets
The lock hides notes inside the app, but it does not encrypt the files. The Face ID, Touch ID or passcode check is done by iOS: Tipmark only knows whether it succeeded.

The widget shows titles and thumbnails on the Home Screen. Locked notes and notes in the trash are left out, and if you lock the whole app the widget shows no notes at all.

## Links
When you add a link to a note, or paste a web address, the iPhone opens that site to get its title and image. The site sees an ordinary visit, with your IP address. The same goes for any other sites it redirects to or loads images from.

## Camera, microphone and local network
iOS asks for your permission the first time each one is needed. Photos and recordings are saved in your notes. Transcription happens on the phone; only the language model is downloaded from Apple. The local network is used to reach an AI service on your home computer.

You can change your mind in the iPhone's Settings.

## Deleting your data
Deleting the app removes the notes stored on the phone. Copies in iCloud, backups (including iPhone backups) and exported files stay where you put them and must be deleted from there.

## Who is responsible
The data controller is Francesco Torino, who develops Tipmark. For questions about privacy or your data, write to [uno@torinz.it](mailto:uno@torinz.it).

## Updates
This text was last updated on January 1, 2027. If the way Tipmark handles data changes, this page changes too.
