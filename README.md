# Dictation

![](images/art.jpg)

Say your message instead of typing it. Dictation writes it down on your Mac, as spoken or as a clear prompt for a coding agent.

There's no panel, only a microphone. Click it and talk, click again, and your words are in the message. Or say a wake phrase, and what you say after it is sent by itself.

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

## The wake phrase

> Coming in 1.8.0, which isn't out yet. Installing gives you 1.7.0, without the wake phrase.

Say your phrase and what you want, in one go: "Hello Captain, add them under their own heading." It works from any app, without touching anything.

![A request said after the wake phrase, sent to the chat by itself](images/wake.gif)

It's off until you turn it on under Settings > Plugins > Dictation, where you also choose the phrase. Any words do, such as Hey Mako or Hello Captain. Two words or more work best.

- **A soft chord** tells you it heard the phrase. You don't have to wait for it.
- **Stop talking** and it's sent as your own message, after 0.8 seconds of quiet. If you break off at a word like "and", it waits 1.5 seconds.
- **It picks the chat.** Ask about your limits, and it goes to the chat about limits, whichever one you have open. Chats in the space you're in come first, and you can name another space. A follow-up like "yes, go ahead" goes to the open chat. If no chat fits, a new one starts with it in your space, and the microphone tells you where it went.
- **Your style applies** here too. A rewrite adds a few seconds.
- **It isn't sent** when the agent is asking you something, because it would count as the answer, or when the chat was closed. The words are copied then, and the microphone tells you why once Mako is in front.
- **To keep it from being sent**, click the microphone or press your shortcut while you talk, with Mako in front, and the words go into the message instead. Escape throws them away.

What to know before you turn it on:

- **The microphone stays on** while Mako is open, with macOS's orange dot. Your Mac listens for the phrase by itself, and nothing goes online for that. Only the last seconds are kept, in memory, until the phrase is heard.
- **Picking the chat takes about 2 to 4 seconds.** A quick model gets what you said, with the names, titles, spaces and folder names of your running chats, and nothing from inside them. It can pick wrong. Turn off **Pick the chat by what you say**, and it always goes to the chat you have open, without a model.
- **Anyone near your Mac can say it**, and so can a video. An agent that works without asking for permission will act on what it's sent.
- **A pause of more than a second** after a whole sentence sends what you've said so far.
- **It needs macOS 26 or later**, and it uses some battery. **Wake phrase only while plugged in** saves that.

## Styles

Pick one by right-clicking the microphone. The examples are real answers, from Sonnet.

![The microphone's menu: As spoken, Engineering with a tick, Debug and Signature](images/menu.jpg)

**As spoken** keeps your words.

**Engineering** turns them into a prompt with the goal, the limits and how to check the work. It also names techniques that fit, each explained in plain words, for the agent to check against your project.

![A message in Mako after Engineering rewrote it](images/message.jpg)

<details><summary>Example</summary>

You say: "um so the settings page needs a dark mode, it should follow the system, no wait, add a switch with three options, light dark and system, and don't touch the login page"

> Add dark mode to the settings page, with a switch offering three options: light, dark and system.
>
> **Requirements**:
> - The switch has three options: light, dark and system.
> - The system option follows the system's appearance.
>
> **Constraints**:
> - Do not touch the login page.
>
> **Techniques**:
> - **`prefers-color-scheme`** (on the web; native platforms have their own appearance setting): the signal for the system's light or dark preference, which the system option would follow, including when it changes while the page is open.
> - **Semantic color tokens** (such as CSS custom properties): colors named by their role, so each theme only swaps the values and can be scoped to leave the login page as it is.
> - **Persisted preference applied before first paint**: the choice is saved and set before anything is drawn, which avoids a flash of the wrong theme on load.
> - **WCAG contrast ratios**: the accessibility standard for readability, to check text and controls in the dark theme.
>
> **Approach**:
> - Read the code this touches, and what calls it, before deciding how to do it. Follow the patterns already there.
> - If the code shows that something above is wrong or conflicts, say so before building around it.
> - Make the smallest change that meets the requirements, and leave unrelated code alone.
> - Cover the changed behavior with tests, and show the command that was run and its result.
> - Report what changed and anything left undone.
> - Check the techniques against this project's stack, its target devices and the current official docs. Use the ones that clearly improve the result, swap any that does not fit for its equivalent here, and tell me in plain words which you used and why.

</details>

**Debug** does the same for a problem: what happens, what should happen, and how to find the cause, with the tools that experts use for that kind of fault.

<details><summary>Example</summary>

You say: "so the login page is broken on phones, no wait, on tablets, I press sign in and nothing happens, on my laptop it's fine, it started after yesterday's update"

> Find the root cause of the login page being broken on tablets.
>
> **Symptom**: On the login page, I press sign in and nothing happens.
>
> **Evidence**:
> - It happens on tablets.
> - On my laptop it's fine.
> - It started after yesterday's update.
>
> **Techniques**:
> - **Remote debugging** (Safari Web Inspector for iPad, Chrome DevTools for Android, if this is a web page): inspects the page running on the tablet from a computer, and shows whether pressing sign in raises an error or sends any request.
> - **Event listener breakpoints**: pause the code when a tap or click happens, showing whether the sign-in handler runs at all and where it stops.
> - **Hit testing** with `document.elementFromPoint`: reports which element is on top at a given spot, showing whether something invisible is catching the tap on the button at tablet screen sizes.
> - **`git bisect`**: searches the history by halves for the change that broke it, narrowing down what in yesterday's update is responsible.
>
> **Method**:
> - Reproduce it first, with one check that fails on this exact symptom. If that is not possible, say what stops you.
> - Before settling on a cause, list the few that could explain it, the suspects among them, and what each one predicts.
> - Test the likeliest first, one thing at a time, and follow it back from the symptom to the first wrong state, citing file and line.
> - Accept a cause only when it explains all the evidence, including where the fault does not happen.
> - Fix the cause and not the symptom, with the smallest change that does.
> - Add a test that fails before the fix and passes after it, and show both results.
> - Report the cause, the proof, what was ruled out, and what else it could affect.
> - Use the techniques that fit this project's stack, swap any that does not for its equivalent here, and tell me in plain words what each one showed.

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
- **Wake phrase**: on or off, the phrase to listen for, whether only while plugged in, and whether it picks the chat.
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
- macOS asks for the microphone the first time you record, or when you turn on the wake phrase. The first time your words are ready, it asks for Accessibility, which lets Dictation type them into the message. Without that it copies your words, and you press Command+V.
- A recording is deleted once it's written down. The words aren't kept.
- What you said is sent to the model you picked, on your own account, only when a style rewrites it.
- The microphone and the shortcut are only there while a chat is open in Mako, and not on its other pages. That includes the page where you start a new chat, so send a first message there by typing. A plugin can't add to Mako's own message box, so a small app shows the microphone over the window.
- While a chat is open in Mako, fn only dictates. What macOS does with it, such as changing the language, is off for that time and comes back when you go to another app or page, or remove the plugin. Together with another key, like fn+delete, it works as always. The very first time you dictate with fn, macOS may still do its own thing as well.
- One recording can be up to 10 minutes long.
- If a rewrite fails, you get your words as spoken, so nothing you said is lost.
- The small app that records comes ready-made, with the program that listens for the wake phrase inside it. Their source is in [`helper/listener`](helper/listener), and `make-app.sh` there makes them again.
- The app isn't checked by Apple (notarized). It comes inside the signed plugin. macOS may ask for the microphone and Accessibility again after an update.

The package is signed with the key fingerprint `85af-15c2-763d-c46d-2a2d-e364-690b-0b0f`. Something broken? [Open an issue](https://github.com/charoiteset/mako-plugin-dictation/issues). [MIT licence](LICENSE).
