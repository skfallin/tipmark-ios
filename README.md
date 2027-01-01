<a id="readme-top"></a>

[![Contributors][contributors-shield]][contributors-url]
[![Forks][forks-shield]][forks-url]
[![Stargazers][stars-shield]][stars-url]
[![Issues][issues-shield]][issues-url]
[![GPL-3.0][license-shield]][license-url]

<br />
<div align="center">
  <a href="https://github.com/skfallin/tipmark-ios">
    <img src="images/logo.png" alt="Tipmark logo" width="80" height="80">
  </a>

<h3 align="center">Tipmark</h3>

  <p align="center">
    Handwritten notes for iPhone: an endless canvas, PDFs, study tools and search that reads your handwriting.
    <br />
    <br />
    <a href="https://github.com/skfallin/tipmark-ios/issues/new?labels=bug">Report Bug</a>
    &middot;
    <a href="https://github.com/skfallin/tipmark-ios/issues/new?labels=enhancement">Request Feature</a>
  </p>
</div>

<details>
  <summary>Table of Contents</summary>
  <ol>
    <li>
      <a href="#about-the-project">About The Project</a>
      <ul>
        <li><a href="#built-with">Built With</a></li>
      </ul>
    </li>
    <li>
      <a href="#getting-started">Getting Started</a>
      <ul>
        <li><a href="#prerequisites">Prerequisites</a></li>
        <li><a href="#installation">Installation</a></li>
      </ul>
    </li>
    <li><a href="#usage">Usage</a></li>
    <li><a href="#roadmap">Roadmap</a></li>
    <li><a href="#contributing">Contributing</a></li>
    <li><a href="#license">License</a></li>
    <li><a href="#contact">Contact</a></li>
    <li><a href="#acknowledgments">Acknowledgments</a></li>
  </ol>
</details>

## About The Project

<p align="center">
  <img src="images/note.png" alt="A note with a formula, a hand-drawn wave and a mind map" width="360">
  &nbsp;
  <img src="images/library.png" alt="The library with folders and notes" width="360">
</p>

Tipmark is a native notes app for iPhone, built around writing by hand. Notes stay on the device unless you turn on iCloud, a backup or one of the integrations. There is no account and no Tipmark server.

**The app's interface is in Italian only.** This README quotes labels as they appear, with a translation.

* **Notes**: infinite, vertical or paged canvas, and text documents with Markdown import/export and Word export. Ten papers, from grid to Cornell, weekly planner and music staff.
* **Drawing**: layers, lasso, ruler and compass, shape correction, canvas rotation and pins.
* **On the canvas**: images, text, tables, links, video, LaTeX formulas, mind maps, and audio recordings that are transcribed and synced with what you write.
* **PDF**: import, annotate and export.
* **Library**: folders, tags, favourites, trash, version history, and one search across handwriting, text, PDFs, images and transcripts.
* **Study**: tape to hide answers, flashcards, timer, calculator, laser pointer.
* **AI, optional**: circle something and ask. It uses Apple's on-device model, or Anthropic or an OpenAI-compatible service with your own key.
* **Connections**: Notion, Todoist, Obsidian, Google Drive backups, widgets, Siri and Shortcuts.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

### Built With

* [![Swift][Swift-badge]][Swift-url]
* [![SwiftUI][SwiftUI-badge]][SwiftUI-url]
* [![PencilKit][PencilKit-badge]][PencilKit-url]
* [![XcodeGen][XcodeGen-badge]][XcodeGen-url]

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Getting Started

There is no App Store version: you build Tipmark yourself with Xcode.

### Prerequisites

* A Mac with Xcode and the iOS 27.2 SDK or later
* An iPhone on iOS 27.2 or later, or the iOS simulator
* [XcodeGen](https://github.com/yonaskolb/XcodeGen), which creates the Xcode project
  ```sh
  brew install xcodegen
  ```
* To run it on an iPhone, an Apple developer team. The app declares iCloud and App Group capabilities, which your team must be able to sign

### Installation

1. Clone the repo
   ```sh
   git clone https://github.com/skfallin/tipmark-ios.git
   cd tipmark-ios
   ```
2. To run on an iPhone, create `Local.xcconfig` with your own values. Git ignores this file. For the simulator you can skip this step
   ```
   APP_ID = com.yourname.tipmark
   DEVELOPMENT_TEAM = YOURTEAMID
   ```
3. Create and open the Xcode project
   ```sh
   xcodegen generate
   open Tipmark.xcodeproj
   ```
4. Choose a device and press Run

To run the tests, create a simulator named `iPhone Duo`, then:

```sh
./t.sh                    # all tests
./t.sh ShapeFitterTests   # one suite
```

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Usage

Tap `+`, then `Nota` (Note), `Documento di testo` (Text document) or `Importa file` (Import file). `Nota con altra carta…` (Note with another paper) lets you pick the paper first.

Everything optional is in `Impostazioni` (Settings). API keys are stored in the iPhone's Keychain.

| To use | You need |
| --- | --- |
| Anthropic or OpenAI-compatible AI | Your own API key |
| Notion | The key of an internal integration, connected to the page you want to use |
| Todoist | Your API key |
| Obsidian | A vault folder that the iPhone can open |
| Google Drive backup | Your own Google Cloud client ID of type iOS. The app shows the steps |

### Good to know

* The app lock hides the app behind Face ID or the passcode. It does not encrypt your notes, and anyone who has a backup file can read it.
* Only import backups you trust: there is no limit yet on how much space a crafted file can take once unpacked.
* iCloud sync, Google Drive backup, sending to Notion and Todoist, and the external display have automated tests or code only. They have not been tried with real accounts and hardware yet.
* Audio, text documents, mind maps, flashcards, the app lock, widgets and Obsidian have been tried in the simulator, not on an iPhone.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Roadmap

- [ ] Limit the unpacked size of imported backups
- [ ] Try iCloud, Google Drive, Notion and Todoist with real accounts

See the [open issues](https://github.com/skfallin/tipmark-ios/issues) for proposed features and known problems.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Contributing

Bug reports, ideas and pull requests are welcome. For a large change, open an issue first. Comments in the code are in Italian.

1. Fork the project
2. Create your branch (`git checkout -b feature/my-change`)
3. Run the tests (`./t.sh`)
4. Commit and push your branch (`git push origin feature/my-change`)
5. Open a pull request

<p align="right">(<a href="#readme-top">back to top</a>)</p>

### Top contributors:

<a href="https://github.com/skfallin/tipmark-ios/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=skfallin/tipmark-ios" alt="Contributors" />
</a>

## License

Distributed under the GNU General Public License v3.0. You can use, change and redistribute Tipmark. If you distribute a modified version, you must make its source code available under the same license. See [`LICENSE`](LICENSE) for the full text.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Contact

[@skfallin](https://github.com/skfallin) on GitHub

Project Link: [https://github.com/skfallin/tipmark-ios](https://github.com/skfallin/tipmark-ios)

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Acknowledgments

* [SwiftMath](https://github.com/mgriebling/SwiftMath), which draws the LaTeX formulas (MIT; its math fonts have their own licenses)
* [Best-README-Template](https://github.com/othneildrew/Best-README-Template)

<p align="right">(<a href="#readme-top">back to top</a>)</p>

[contributors-shield]: https://img.shields.io/github/contributors/skfallin/tipmark-ios.svg?style=for-the-badge
[contributors-url]: https://github.com/skfallin/tipmark-ios/graphs/contributors
[forks-shield]: https://img.shields.io/github/forks/skfallin/tipmark-ios.svg?style=for-the-badge
[forks-url]: https://github.com/skfallin/tipmark-ios/network/members
[stars-shield]: https://img.shields.io/github/stars/skfallin/tipmark-ios.svg?style=for-the-badge
[stars-url]: https://github.com/skfallin/tipmark-ios/stargazers
[issues-shield]: https://img.shields.io/github/issues/skfallin/tipmark-ios.svg?style=for-the-badge
[issues-url]: https://github.com/skfallin/tipmark-ios/issues
[license-shield]: https://img.shields.io/github/license/skfallin/tipmark-ios.svg?style=for-the-badge
[license-url]: https://github.com/skfallin/tipmark-ios/blob/main/LICENSE
[Swift-badge]: https://img.shields.io/badge/Swift-F05138?style=for-the-badge&logo=swift&logoColor=white
[Swift-url]: https://www.swift.org/
[SwiftUI-badge]: https://img.shields.io/badge/SwiftUI-0D84FF?style=for-the-badge&logo=swift&logoColor=white
[SwiftUI-url]: https://developer.apple.com/swiftui/
[PencilKit-badge]: https://img.shields.io/badge/PencilKit-000000?style=for-the-badge&logo=apple&logoColor=white
[PencilKit-url]: https://developer.apple.com/documentation/pencilkit
[XcodeGen-badge]: https://img.shields.io/badge/XcodeGen-147EFB?style=for-the-badge&logo=xcode&logoColor=white
[XcodeGen-url]: https://github.com/yonaskolb/XcodeGen
