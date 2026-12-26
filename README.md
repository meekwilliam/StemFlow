# StemFlow

A menu bar app that lets AirPods stem presses control Wispr Flow.

> Unofficial. Not made by or connected with Wispr Flow or Apple. So far it has only been tested on one Mac
> with one pair of AirPods Pro.

- **Single press:** starts or stops Flow hands-free mode.
- **Say "press enter":** ends the dictation, and Flow sends the message.
- **Taking an AirPod out:** pauses your audio, and putting it back in resumes it. Flow is not affected.

While it is on, it plays silent audio and registers as the "now playing" app, so macOS sends
play/pause presses to it instead of Music. A press opens one of Flow's own links:
`wispr-flow://stop-hands-free` if Flow is using the mic, otherwise `wispr-flow://start-hands-free`.
That needs no permission, and it does not matter which shortcuts are set in Flow.

Other apps take the presses when they start playing, so StemFlow takes them back. While it is on, a press
does not pause your audio. A double press does nothing.

AirPods send the same signal for a press and for being taken out, so StemFlow also checks whether an AirPod
just moved. If one did, it pauses or resumes the other app instead of starting Flow, and briefly mutes the
Mac's speakers so the sound does not come out there first. macOS can send play and pause to StemFlow even when
it steps aside, so a small helper process receives the presses, and StemFlow closes it for a moment to let
the command through. That is why Activity Monitor shows StemFlow twice.

Flow only acts on "press enter" after dictation ends. So while a dictation you started from StemFlow is
running, StemFlow also listens through the Mac's built-in mic and stops Flow when those are your last words.
Speech is recognized on the Mac; StemFlow does not save or send it.

Requires macOS 13 or later.

## 1. Set up Wispr Flow

1. **Microphone:** use the Mac's built-in mic, not the AirPods. When an app records from the AirPods
   mic, macOS can treat a stem press as mute/unmute, so the press that stops dictation may never arrive.
2. **Music:** leave the experimental "Pause music while dictating" off. Its pause could reach StemFlow
   and look like another press.
3. **Press enter:** turn on the "press enter" command in Flow's experimental settings.

## 2. Build and run in Xcode

1. Download this project (**Code > Download ZIP**) and open `StemFlow.xcodeproj`.
2. Select the **StemFlow** project, then the **StemFlow** target, then **Signing & Capabilities**.
   Choose your **Team** (a free Apple ID works; add it in Xcode's Accounts settings) and set
   **Signing Certificate** to **Development**. "Sign to Run Locally" works too.
3. Press **Cmd+R**. An AirPods icon appears in the menu bar. There is no Dock icon or window.

## 3. Try it

1. Click into a text field and choose **Start or Stop Flow Now** from the menu. Flow should start listening.
   Choose it again to stop. This tests Flow without the AirPods. If Flow asks whether other apps may start
   dictation, click **Allow**.
2. With the AirPods as the Mac's sound output, press the stem once. Flow should start.
   Press again to stop.
3. Press once, say a message, then say "press enter" and pause. Flow should stop and send it.

On first launch macOS asks to allow the **Microphone** and **Speech Recognition**. Both are only for
"press enter".

## Keep it installed

In Xcode choose **Product > Show Build Folder in Finder**, open `Products/Debug`, and copy
`StemFlow.app` to Applications. Quit the Xcode copy and open that one. To start it at login, add it in
**System Settings > General > Login Items**.

## Menu

| Item | What it does |
| --- | --- |
| Status line | Shows the last press received, or what is wrong |
| Enabled | Turns StemFlow on or off. Off gives the press back to other apps |
| Stop When I Say "Press Enter" | Turns that feature on or off. When off, StemFlow does not use the microphone |
| Start or Stop Flow Now | Does the same as a press |

## Troubleshooting

| Problem | Fix |
| --- | --- |
| The time of the last press does not change | Check the AirPods are the Mac's output and not connected to your iPhone |
| The time changes but Flow does nothing | Check Flow is open and signed in, and that it is not blocking other apps from starting dictation |
| Saying "press enter" does not stop Flow | Pause for a second after it. Start the dictation from StemFlow, not with Flow's shortcut. Check **Microphone** and **Speech Recognition** in **Privacy & Security** |
| Flow stops but does not send | Turn on the "press enter" command in Flow |
| Dictation starts when you take an AirPod out | StemFlow cannot tell that the AirPod moved. Check **Automatic Ear Detection** is on in the AirPods settings. If a macOS update broke this, turn it off instead; your audio then no longer pauses |
| The Mac's speakers stay muted | StemFlow was stopped while pausing your audio. Open it again, or turn the volume up |

## Good to know

- StemFlow asks macOS whether Flow is using the mic, so it stays right if you stop Flow another way. macOS
  before 14.2 cannot report that; there StemFlow just alternates, and may need an extra press.
- The keyboard's play/pause key also triggers Flow, and its next key does nothing, while StemFlow is on.
- To pause audio with an AirPods press again, turn off **Enabled** in the StemFlow menu.
- Noticing that an AirPod moved, and pausing another app, use parts of macOS that Apple does not document.
  A macOS update could break them.
- A press within about a second of moving an AirPod is ignored or goes to the other app.
- If you pause a video yourself and take an AirPod out within a few seconds, putting it back in can start the
  video again.
- For a few seconds after audio starts or resumes, a press can still go to the app playing it.
- Silent audio keeps the AirPods active and stops the Mac from idle sleeping. StemFlow pauses it while the
  display is off.
- The App Sandbox is off and the app is meant for personal use, not the App Store.

## Credits

[pods-control](https://github.com/raulgg/pods-control) (MIT) showed which Core Audio properties report
whether each AirPod is in an ear.

## License

[MIT](LICENSE)
