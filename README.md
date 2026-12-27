# Dictation

![](images/art.jpg)

Say your message instead of typing it. Dictation writes it down on your Mac, as spoken or as a clear prompt for a coding agent.

There's no panel, only a microphone. Click it and talk, click again, and your words are in the message.

![Clicking the microphone, talking, and the words appearing in the message](images/talk.gif)

## The microphone

While you talk it turns into a thin line that follows your voice. Then it says Writing until your words are ready.

![The microphone, the line that follows your voice, and Writing](images/icon.jpg)

- **Click it** to start, and again to stop.
- **Or use the fn key.** Hold it, talk and let go, or press it twice to start and twice again to stop.
- **Or use the shortcut**, Shift+Command+Space. Hold it, talk and let go, or press it once to start and again to stop.
- **Escape** cancels, and nothing is written.
- **Drag it** to move it. It starts in the message box's row of buttons, and stays where you put it. A Mako that says where the message box is has it right beside the buttons, in New session too. In others it's further left while the right panel is closed.
- **Right-click it** to pick one of the four styles. The one in use has a tick.

If it can't type into the message, it says "Copied. Press ⌘V" and you paste the words yourself. When it does type them, it gives back whatever you had copied before.

## Styles

Pick one by right-clicking the microphone. The examples are real answers, from Sonnet.

![The microphone's menu: As spoken, Engineering with a tick, Debug and Signature](images/menu.jpg)

**As spoken** keeps your words.

**Engineering** turns them into a prompt with the goal, the limits and how to check the work.

![A message in Mako after Engineering rewrote it](images/message.jpg)

<details><summary>Example</summary>

You say: "um so the settings page needs a dark mode, it should follow the system, no wait, add a switch with three options, light dark and system, and don't touch the login page"

> Add dark mode to the settings page, with a switch offering three options: light, dark and system.
>
> **Constraints**:
> - Do not touch the login page.
>
> **Approach**:
> - Read the code this touches, and what calls it, before deciding how to do it. Follow the patterns already there.
> - If the code shows that something above is wrong or conflicts, say so before building around it.
> - Make the smallest change that meets the requirements, and leave unrelated code alone.
> - Cover the changed behavior with tests, and show the command that was run and its result.
> - Report what changed and anything left undone.

</details>

**Debug** does the same for a problem: what happens, what should happen, and how to find the cause.

<details><summary>Example</summary>

You say: "so the login page is broken on phones, no wait, on tablets, I press sign in and nothing happens, on my laptop it's fine, it started after yesterday's update"

> Find the root cause of the login page being broken on tablets.
>
> **Symptom**: I press sign in and nothing happens.
>
> **Evidence**:
> - It happens on tablets.
> - On my laptop it works fine.
> - It started after yesterday's update.
>
> **Method**:
> - Reproduce it first, with one check that fails on this exact symptom. If that is not possible, say what stops you.
> - Before settling on a cause, list the few that could explain it, the suspects among them, and what each one predicts.
> - Test the likeliest first, one thing at a time, and follow it back from the symptom to the first wrong state, citing file and line.
> - Accept a cause only when it explains all the evidence, including where the fault does not happen.
> - Fix the cause and not the symptom, with the smallest change that does.
> - Add a test that fails before the fix and passes after it, and show both results.
> - Report the cause, the proof, what was ruled out, and what else it could affect.

</details>

**Signature** is your own. Choosing it opens a box where you write how you want your words written.

<details><summary>Example, with the description "Short and friendly, no greeting."</summary>

You say: "um hey can you tell Mia that the new icons look great but uh the bell is a bit too small and we ship on Friday"

> Tell Mia the new icons look great, but the bell is a bit too small, and we ship on Friday.

</details>

If you correct yourself halfway, a rewrite keeps only what you settled on. It stays in the language you spoke.

## Speech engines

| Engine | Needs | Your voice |
|---|---|---|
| Built in | nothing to install | stays on your Mac |
| Whisper | a 1.6 GB download, which starts when you choose it, with [Homebrew](https://brew.sh) | stays on your Mac |
| Groq | a key from [console.groq.com](https://console.groq.com/keys) | is sent to Groq |

Built in is best on macOS 26 or later, where it listens in the first three languages of your Mac. Older versions use Apple's earlier recognizer, in one language. Whisper is better when you mix languages.

If Groq can't be reached, your Mac writes it down instead.

## Settings

In Mako, under Settings > Plugins > Dictation:

![Dictation's settings in Mako](images/settings.jpg)

- **Speech engine**: one of the three above.
- **Shortcut**: Shift+Command+Space, Control+Option+D, Control+Shift+Space, or off.
- **fn key**: on or off.
- **Model**: which model rewrites your words. Empty uses the agent Mako starts with. Or type the name of any model you have in Mako.
- **Groq API key**: only for Groq. The command **Dictation: check the Groq key** tells you if it works.

## Install

**Let an agent do it.** Paste this into any chat in Mako:

```text
Install the "Dictation" plugin for Mako on this Mac. Download https://raw.githubusercontent.com/charoiteset/mako-plugin-dictation/main/install.sh, read it, tell me in a sentence or two what it does, then run it with: sh install.sh
If something is missing, such as Node, ask me before you install it. Don't allow the plugin's permissions for me, I'll do that in Mako. Never ask me for a key or password in this chat.
```

**Or from Mako's store.** Open Settings > Plugins > Registries and add `https://github.com/charoiteset/mako-plugin-dictation`. Install Dictation under Find plugins, allow what it asks for, and run **Set up Dictation** from the Command Palette (Command+K). That gives you a prompt that finishes the job.

**Or in Terminal.** `curl -fsSL https://raw.githubusercontent.com/charoiteset/mako-plugin-dictation/main/install.sh | sh`

Update and remove it in Mako, under Settings > Plugins. Its helper follows by itself.

## Good to know

- Needs a Mac with macOS 13 or later, Mako 0.32.3 or later, and [Node](https://nodejs.org). The styles that rewrite also need an agent that works in Mako, signed in, such as Claude Code or Codex.
- macOS asks for the microphone the first time you record. The first time your words are ready, it asks for Accessibility, which lets Dictation type them into the message. Without that it copies your words, and you press Command+V.
- A recording is deleted once it's written down. The words aren't kept.
- What you said is sent to the model you picked, on your own account, only when a style rewrites it.
- The microphone and the shortcut are only there while a chat is open in Mako, and not on its other pages. That includes the page where you start a new chat, so send a first message there by typing. A plugin can't add to Mako's own message box, so a small app shows the microphone over the window.
- While a chat is open in Mako, fn only dictates. What macOS does with it, such as changing the language, is off for that time and comes back when you go to another app or page, or remove the plugin. Together with another key, like fn+delete, it works as always. The very first time you dictate with fn, macOS may still do its own thing as well.
- One recording can be up to 10 minutes long.
- If a rewrite fails, you get your words as spoken, so nothing you said is lost.
- The small app that records comes ready-made. Its source is in [`helper/listener`](helper/listener), and `make-app.sh` there makes it again.

The package is signed with the key fingerprint `85af-15c2-763d-c46d-2a2d-e364-690b-0b0f`. Something broken? [Open an issue](https://github.com/charoiteset/mako-plugin-dictation/issues). [MIT licence](LICENSE).
