<img src="docs/icon.png" width="112" alt="Cadran Agents icon">

# Cadran Agents

**Your coding agents' sessions and quotas, on the edge of your screen.** · [Version française, plus complète](README.md)

*Cadran* is French for a dial or gauge.

A native macOS panel on the edge of your screen (left, right, or a bar under the menu bar) that shows at a glance which sessions are waiting for you, and how much of your coding agent plans you have used: Codex (ChatGPT), Claude Code, Antigravity, Copilot, Cursor and Mistral Vibe.

[![Excerpts from the Cadran Agents overview film](docs/promo.gif)](https://grafikid-lab.github.io/cadran-agents/?lang=en#promo)

**[Watch the overview film](https://grafikid-lab.github.io/cadran-agents/?lang=en#promo)** (44 s, with sound, on-screen text in French). Where your plans stand, which session is waiting for you, where your tokens go: it all sits on the edge of your screen, and you keep the agents you already have.

- One ring per service, with a tick for the time elapsed. Hover for the 5 h and weekly windows, their reset, the cost of the week as an API equivalent, and the day the week will run out if you keep the same pace.
- A sessions ring counts the sessions waiting for you. Click one to open it where it runs: Claude app, Codex, PhpStorm Air, herdr, Terminal, iTerm2, WezTerm, Ghostty, VS Code and more.
- An Activity dashboard ties sessions, usage and models together (click the cost in a bubble, or Settings > Activity). Usage is in dollars at API rates (today, 7 days, 30 days). Quotas are in percent, one lane per limit on a shared calendar: how often a 5 h window fills up and how long you wait, what each day takes from the week, the last eight weeks, and where there is room left. Click any window, even a past one, to see what filled it, which session costs most and how large its context is, what a reply costs with each model, and the same work at another model's rate. Every click filters the rest. Open a session, reopen a closed one, or copy the command that resumes it.
- When a plan runs out, the bubble names the service on show with the most room left. Right-click the panel for quick actions. A hidden panel comes back from the menu bar icon, or the next time the app opens.
- Everything is read on your Mac or through the official CLIs. The app reads no token.

## Films

One topic each, about half a minute, with sound. On-screen text is in French.

<table>
<tr>
<td width="33%" valign="top">
<a href="https://grafikid-lab.github.io/cadran-agents/?lang=en#sessions"><img src="docs/video/sessions.jpg" alt="Watch the Sessions film, 30 seconds"></a>

**[Sessions](https://grafikid-lab.github.io/cadran-agents/?lang=en#sessions)** (30 s)

One agent is done, another is waiting for you: you see it, and one click opens the right session.

</td>
<td width="33%" valign="top">
<a href="https://grafikid-lab.github.io/cadran-agents/?lang=en#quotas"><img src="docs/video/quotas.jpg" alt="Watch the Quotas film, 26 seconds"></a>

**[Quotas](https://grafikid-lab.github.io/cadran-agents/?lang=en#quotas)** (26 s)

Before the white tick, you have room; past it, you are going too fast. And when a plan runs out, the app tells you which one is still free.

</td>
<td width="33%" valign="top">
<a href="https://grafikid-lab.github.io/cadran-agents/?lang=en#activite"><img src="docs/video/activite.jpg" alt="Watch the Activity film, 31 seconds"></a>

**[Activity](https://grafikid-lab.github.io/cadran-agents/?lang=en#activite)** (31 s)

Where your tokens go, by service, project and model. Then what you have left, the freest agent first.

</td>
</tr>
</table>

Music in the films: ["Nonstop"](https://incompetech.com/music/royalty-free/index.html?isrc=USUAN1600042) by Kevin MacLeod (incompetech.com), licensed under [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/). Edited to length for each film, played 1.6% faster, sound effects added. The app license does not apply to this music.

## Screenshots

The app is in English or French, following macOS; these screenshots are in French. The figures and sessions shown, here and in the films, are examples.

<table>
<tr>
<td width="40%"><img src="docs/panel-sessions.png" alt="The session list: blocked, to read, working, idle"></td>
<td>

**Sessions: which one is waiting?**

Blocked, to read, working: the state of each agent, live. One click opens the right session in the right app. Filter the list by app, and pin what matters.

</td>
</tr>
<tr>
<td><img src="docs/panel-claude.png" alt="The panel on the right edge, with the Claude Code bubble open: 5 h window and week, with the tick of time elapsed"></td>
<td>

**Quotas: how much is left?**

The current 5 hours, the whole week, and the white tick of time going by: before it, you have room; past it, you are going too fast. Plan used up? The bubble names the agent that is still free.

</td>
</tr>
</table>

**Activity: where do your tokens go?** In dollars, what the work would have cost at API rates, by service, project and model. In percent, every 5 h window and every week, what filled them, and the room left on each agent.

<p>
<img src="docs/activity.png" width="410" alt="Activity dashboard, usage view: cost by day, service, project and model">
<img src="docs/activity-quotas.png" width="410" alt="Activity dashboard, quota view: each service's week against the time elapsed">
</p>

<img src="docs/panel-top.png" width="824" alt="The panel as a bar under the menu bar, with the Claude Code bubble open">

## Install

Requires macOS 14 or later on Apple silicon. In English or French, following macOS (System Settings > General > Language & Region > Applications changes it for this app only).

1. Download `CadranAgents.zip` from the [latest release](../../releases/latest), unzip it and drag `Cadran Agents.app` to `/Applications`.
2. The app is not notarized by Apple. The first time, allow it in **System Settings > Privacy & Security** with **Open Anyway**, or run:
   ```
   xattr -dr com.apple.quarantine "/Applications/Cadran Agents.app"
   ```

From source, with the Command Line Tools only: `./build-app.sh` then `open "build/Cadran Agents.app"`, or `./build-app.sh install`.

## Connect each service

On first launch the app shows only the services found on this Mac. A service it cannot read tells you what to do.

| Service | What it needs | What you see |
|---|---|---|
| Codex | `codex` CLI, signed in | 5 h, week |
| Claude Code | `claude` CLI, signed in | 5 h, week, Fable week if your plan has one |
| Antigravity | `agy` CLI, signed in | 5 h, week, per model group |
| Copilot | GitHub `gh` CLI, signed in | quota of the month |
| Cursor | the app | plan and cost over 7 days (no readable limits) |
| Vibe | the app or `vibe` CLI | plan and tokens over 7 days (no readable budget) |

## Settings worth knowing

- **When the mouse is elsewhere**: the panel stays full, becomes narrow (small rings and figures) or tucks into the edge.
- **Hide while an app is full screen**, with a keyboard shortcut to call the panel anyway.
- **Sessions only**: hide every ring in Services and keep the sessions.
- **Sessions**: the ring shows a coral **?** when an agent asks you something, even when the question is only the last line of its answer (Claude Code, Codex, Antigravity). It stays until you reply; click its coral mark in the list to dismiss it.
- **Notifications**, off by default: a blocked session, a used-up quota that is back, a quota going over 80% or 95%.
- **Power saving**: each service read every 10 minutes.

## Known limits

- Copilot goes through an internal GitHub API that can change without notice. Session files are internal, undocumented formats too.
- Service names and logos belong to their owners and are used only to identify them; this project is affiliated with none of them.

## License

Free, with source code anyone can read. [PolyForm Shield License 1.0.0](LICENSE.md):

- **Allowed**: use the app, at work too, read the code, change it and share it.
- **Not allowed**: use it to provide a competing product, paid or free, on its own or inside another one.

This summary does not replace the license text. It is not an "open source" license in the strict sense, which would require allowing resale. For any other use, open an [issue](../../issues).
