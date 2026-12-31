<div align="center">

<img src="https://github.com/user-attachments/assets/57e90897-4b5c-459a-9d64-4a2139da2284" alt="Ikemen GO Dojo Mode Logo" width="240" />

---

**The Ikemen GO Dojo** delivers a complete experience for Trials, Game Tutorials and Character Guides.

[Wiki](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki) · [Releases](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/releases) · [Sample Definition Files](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode-Sample-Definition-Files)
</div>

## Overview
The Ikemen GO Dojo is the natural evolution of the Trials Mode module I had developed. 
Dojo Mode also lets you teach players your game's systems, and how to play your characters.
The Dojo is a drop-in module that adds the following modes to Ikemen GO:

- **Trials**: combo trials for each character, with saved clears and best times.
- **Game Tutorial**: lessons about your game's systems, such as movement, offense and defense.
- **Character Guides**: lesson plans that teach a single character - their specials, their combos, and the way they are meant to be played.
- **Combined Tutorial**: the Game Tutorial and a character's guide in a single list. This one is optional, and off by default.

This readme covers the highlights and gets you up and running.
For everything else, I recommend you consult [the wiki](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki).

## Preview

https://github.com/user-attachments/assets/66ddcaad-c69e-4ae2-86d8-92859f447b56

## Features
- **Simple Authoring**: trials and lessons are written in plain-text files, with a syntax that should look familiar if you've ever edited a def file.
- **Flexible Steps**: check for hits, throws, projectiles, helpers, counter-hits, blocking and more. You can condense several moves into one step, or accept any of several moves with the `|` "or" operand.
- **Teaching Aids**: add instruction pages, hints, textboxes and repetitions to help the player along.
- **Demonstrations**: let the CPU show the player how it's done. You can record demos in-game instead of writing them by hand.
- **Dummy Control**: set the dummy's stance, guarding, button presses, life and position, or script a complex series of actions.
- **Chapters and Gating**: group trials and lessons into chapters, and optionally have the player unlock them one at a time.
- **Speedrun and Progress**: clears, best times and speedrun times are saved for each character, and they survive changes to your definition files.
- **Multi-Language Support**: all text supports language-suffixed keys.
- **Fully Customizable UI**: fonts, backgrounds, animations, sounds... every aspect of the UI can be customized, with a vertical layout or a horizontal one in the style of KOF XIV.

## Installation
> [!IMPORTANT]
> Upgrading from Trials Mode? Back up and delete `external/mods/trials/` first, and see [MIGRATION.md](MIGRATION.md) for a step-by-step guide.

1. Extract the archive into your Ikemen GO folder. The module lives in `external/mods/dojo/`, and Ikemen GO loads it automatically.
2. Launch the game. You'll find a new **Dojo** submenu at the end of the main menu.
3. Try out the Game Tutorial! The module ships with a set of sample lessons, so there's something to play straight away.

That's all you need to do.
If you'd rather have the modes elsewhere in your main menu, see [Main Menu Entries](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Installation#main-menu-entries).

## Writing Your First Trial
Let's create a trial for `kfm_zss`.
First, point the character's `.def` to a trials file:

```ini
[Files]
trials = trials.def
```

Then, create `trials.def` in the character's folder:

```ini
[TrialDef, KFM's First Trial]
step.1.text = Strong Kung Fu Palm
step.1.glyphs = _QDF^Y
step.1.stateno = 1010

[TrialDef, Kung Fu Juggle Combo]
dummypos = right-corner

step.1.text = Kung Fu Knee and Extra Kick
step.1.glyphs = _F_F_+^K_.^K
step.1.stateno = 1060, 1055

step.2.text = Crouching Jab
step.2.glyphs = _D_+^X
step.2.stateno = 400

step.3.text = Weak Kung Fu Palm
step.3.glyphs = _QCF_+^X
step.3.stateno = 1000
```

Each `[TrialDef, <name>]` is a trial, and each trial is a sequence of steps.
`stateno` is the most important parameter: it's the state the character must be in for the step to count, and you'll find it in the character's own files.
By default the move also has to hit, and the steps have to combo into each other.
`text` and `glyphs` are what the player sees on screen.

Lessons work exactly the same way, but they start with `[Lesson, <name>]` instead:

- For a **Character Guide**, add `tutorial = tutorial.def` to the character's `.def` and write your lessons there.
- For your **Game Tutorial**, use the `gametutorial.def` that ships with the module as a starting point.

See [Writing Trials and Lessons](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Writing-Trials-And-Lessons) for all of the available parameters and [full examples](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Writing-Trials-And-Lessons#full-examples).
You can also find sample files for some of my favourite characters in [this repo](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode-Sample-Definition-Files).

## Making It Your Own
There are three files in `external/mods/dojo/` you'll likely want to edit:

- **`config.ini`** controls how the modes behave: which ones are enabled, which characters and stages are used, and so on. Note that the Game Tutorial ships with `kfm_zss` as both the player and the dummy, so change `TutorialPlayerChar` and `TutorialDummy` if you want to use your own characters.
- **`dojo.def`** controls how everything looks. It's set up for the [ikemen1 screenpack](https://github.com/ikemen-engine/Ikemen_GO-Elecbyte-Screenpack) at 1280×720, so you'll probably need to adjust it for yours.
- **`gametutorial.def`** holds the sample Game Tutorial lessons. Replace them with your own!

## Learn More
| Wiki page | What you'll find |
|---|---|
| [Installation](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Installation) | What each file does, main menu entries, and migrating from Trials Mode. |
| [The Dojo Modes](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/The-Dojo-Modes) | How each mode works, the list screen, and gating. |
| [Writing Trials and Lessons](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Writing-Trials-And-Lessons) | Every parameter for trials, lessons and steps, with examples. |
| [Demos and Dummy Scripts](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Demos-And-Dummy-Scripts) | Writing and recording demonstrations and dummy routines. |
| [Configuration](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Configuration) | Every option in `config.ini`. |
| [dojo.def Options](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/dojo.def-Options) | Every UI parameter in `dojo.def`. |
| [Pause Menu Options](https://github.com/two4teezee/Ikemen-GO-Dojo-Mode/wiki/Pause-Menu-Options) | The pause menus, player preferences, Speedrun, and progress. |

## AI Use Disclosure
> [!NOTE]
> This project was completely handwritten prior to version 0.99.5.
> From the next version on, AI tools were used extensively to refactor code, maintain and improve documentation, and implement new features.
> AI was also used in the generation of the Ikemen GO Dojo Mode logo.

## License
Released under the MIT License.
You're free to use, modify and redistribute the module, including in commercial projects, as long as the copyright notice and license text stay with it.
See [LICENSE](LICENSE).
Versions released before the license change remain available under the GNU LGPL v2.1.
