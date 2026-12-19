<p align="center">
  <img src="macOS/PromptInjector/Resources/Design/Logo.png" width="80" alt="Prompt Injector logo">
</p>

<h1 align="center">Prompt Injector</h1>

<p align="center">
  A native macOS menu bar app for saving coding prompts and inserting them into Codex.
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#keyboard-shortcuts">Shortcuts</a> ·
  <a href="#weekly-picks">Weekly Picks</a> ·
  <a href="#privacy-and-storage">Privacy</a>
</p>

Save a debugging technique alongside the post it came from. The next time a test fails, press <kbd>⇧</kbd> <kbd>⌥</kbd> <kbd>Space</kbd> to find your prompt and insert it into Codex. **You decide when to send it.**

The library works offline. You need an OpenAI API key for Companion chat, assisted drafting and Weekly Picks. The interface and built-in examples are currently in Simplified Chinese.

[Library screenshot](docs/images/design/20261212T040804Z/library.png) · [Editing workspace](docs/images/design/20261212T040804Z/workbench.png) · [Floating launcher](docs/images/design/20261212T040804Z/launcher.png)

## Quick start

Build from the repository root on **macOS 14 or later** with a **Swift 6** toolchain.

```sh
bash scripts/build-app.sh
open "build/Prompt Injector.app"
```

1. The app opens your library. Preview any of the seven built-in prompts. Browsing and copying work without Accessibility access.
2. Click in the main Codex input field. Press **Shift + Option + Space** to bring up the floating launcher.
3. Choose a category, open a prompt, and press **Command + Return**. Review the text in Codex before sending it.

To insert text, enable the app in **System Settings → Privacy & Security → Accessibility**. If the target field changes, use **Copy** or focus the field and reopen the launcher.

## Build your library

Click the Dock or menu bar icon to open the management window. Search by title or summary. Click **+** to add an entry. Each entry keeps the original text, source, explanation, and prompt separate.

**Write a prompt yourself.** Choose manual entry, fill in both the original note and the prompt, then review the title and category. Confirm and save. Try this prompt on a failing test.

> Reproduce the failure with the smallest input you can find. Explain the cause, make one focused change, and run the same check again. Tell me which adjacent case you tested.

**Draft from a post.** Use the key icon in the editor to save your OpenAI API key in macOS Keychain. Paste the text or a public HTTPS link. Identify the techniques, select the ones you want, and generate drafts. You can edit each result and save only the entries you confirm. Unfinished work stays in local drafts.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| Option + Space | Open, refocus or hide Companion |
| Shift + Option + Space | Show or hide the launcher from any app |
| ↑ / ↓ | Move through categories or prompts |
| Return | Open the selected category or prompt |
| Shift + Return | Go back one level |
| Escape | Go back, or hide the launcher at the top level |
| Command + Return | Insert the full prompt from the detail view |
| Command + , | Open the management window when Prompt Injector is active |

Only the shortcut opens the launcher. Right-click or Control-click the menu bar icon to access the app menu and switch to **Control + Shift + Space** if the default shortcut is taken. The launcher remembers your selection and reading position.

## Companion

Press **Option + Space** and type your question. If another app owns the shortcut, right-click the Prompt Injector menu bar icon and choose **伴侣窗口**. Return sends a message to OpenAI from the chat composer. Shift + Return inserts a line break, Command + Period stops the answer, and Escape hides the window. Command + N starts a separate conversation. Hover over the panel to reveal Close and New Chat. In the main management window, select **历史对话** to resume an earlier chat or **个人记忆** to import, edit and remove preferences. The floating window only handles reading and writing.

Companion saves chats and drafts locally. It summarizes older turns for long conversations and learns preferences from recent messages. When idle it can compare excerpts across chats. These background requests use the same paid API. Removing a preference leaves original chat messages intact. [Development checks and limitations](docs/companion-verification.md).

## Weekly Picks

**Weekly Picks runs on demand.** Select **Weekly Picks** in the management sidebar to check the previous Monday through Sunday in your local time zone. There is no background schedule. A successful key import from the menu bar also opens this page.

The app reads the OpenAI and Claude feeds on V2EX and uses OpenAI web search for public posts on Reddit and X. Each issue contains up to three techniques, with a concrete step to try and a link to the original post. Follow a link and add the post through **+** if you want it in your library.

- The latest saved issue is available offline.
- The app records one selection attempt per week. Reopening the page after a failed selection keeps the last saved issue and avoids a second request.
- Missing keys and feed errors happen before that attempt. Fix the issue and reopen the page to retry.

## Privacy and storage

| Action | What leaves your Mac |
| --- | --- |
| Browse, search, edit manually, copy, or view usage statistics | Nothing is sent to a network service |
| Insert a prompt | The full prompt goes to the captured input field. The app never submits it |
| Read a public link | The app requests the page from its host |
| Identify techniques or generate prompts | OpenAI receives the relevant text and, for generation, the source, surrounding context, and category names and IDs |
| Companion | OpenAI receives the current question, relevant preferences and conversation context. Summaries, learning and cross-chat consolidation send selected material separately. |
| Generate Weekly Picks | OpenAI receives public post candidates, the date range, and your category names and IDs |

OpenAI requests can incur charges. The app uses your own key and sets `store: false` on Responses API requests.

For a complete backup, quit the app and copy the databases and the Companion directory from `~/Library/Application Support/Prompt Injector/`. The library lives in `library.sqlite3`. Drafts, usage events, and the saved weekly issue live in `library-activity.sqlite3`. Companion stores conversations and personal memory in `Companion/conversations.sqlite3`.

## Development

The app uses Swift, AppKit, Swift Package Manager, and SQLite. Tests also require Python 3.

```sh
python3 scripts/test-suite.py --tier fast
python3 scripts/test-suite.py --tier merge
```

Run the full suite (`python3 scripts/test-suite.py`) in a dedicated macOS desktop session with screen capture access. It focuses windows and switches Spaces during full-screen tests. Test reports are written to `artifacts/tests/`.

<details>
<summary>Try an isolated review build</summary>

Use a fresh output directory to try the interface with sample data, a private clipboard, and simulated AI responses. This build leaves your regular library, global shortcut, and external input fields alone.

```sh
review_dir="$(mktemp -d)" &&
PROMPT_INJECTOR_REVIEW=1 \
PROMPT_INJECTOR_SIGN_IDENTITY=- \
PROMPT_INJECTOR_BUILD_DIR="$review_dir/build" \
PROMPT_INJECTOR_APP_OUTPUT="$review_dir/Prompt Injector Review.app" \
bash scripts/build-app.sh &&
open "$review_dir/Prompt Injector Review.app"
```

With the review app in front, use **Shift + Command + L** for the launcher and **Command + ,** for the management window. Enter `https://example.com` in the original text or link field to try the two sample techniques offline.

</details>

Further reading in Chinese · [Architecture](docs/architecture.md) · [Build and signing](docs/development.md) · [AI and privacy](docs/llm.md) · [Testing](docs/testing.md) · [Troubleshooting](docs/debugging.md) · [Changelog](CHANGELOG.md)
