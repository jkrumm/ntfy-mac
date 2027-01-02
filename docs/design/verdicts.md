# Window verdicts

What the owner decided about the windows and the menu bar panel. Check a UI change against it. A row is what the app should do, not proof that it does it today; fixing a row the change does not touch is separate work.

"A still picture shows it" says whether one [UI snapshot](../ui-snapshots.md) can tell.

| Verdict | A still picture shows it |
|-|-|
| A short message opens below the list | yes |
| No empty pane that says nothing is selected | yes |
| Colour carries meaning; times and counts are grey | yes |
| A muted topic stays out of the overview | yes |
| Marking done moves nothing | no: compare before and after |
| Opening the app shows messages, never Settings | no: `WindowRouterTests` |
| What is done often is one click or a right click | partly |
| Text, symbols and switches are drawn right in light and dark | yes |
| Everything works by keyboard, and a key means the same in every window: Cmd-D Done, Cmd-K Done All, Shift-Cmd-K Read All, Cmd-Y History, Return open (in History it goes to the message's text, and Cmd-O opens the link), P pause, 1 2 3 answer | no |
