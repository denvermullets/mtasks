# Glossary

## Issues and projects

**Home team**
The one team an issue belongs to. It gives the issue its identifier (e.g. `JAIT-12`), its lanes and its labels, and its members may always open and edit it. Putting an issue into a project never changes its home team.

**Project's team**
The one team that owns a project. A project has exactly one. Its members may open, edit and remove that project's cross-team issues, but may not delete them, move them to another team or create sub-issues under them, and get no other access to those issues' home teams.

**Cross-team issue**
An issue in a project whose team is not the issue's home team. An issue is in at most one project.
_Avoid_: shared issue, linked issue

## Terminal Host

**Host**
A desktop Mac running `jait-host`, which owns the Terminals. Rails knows a Host only by an id, a status (online, asleep or offline) and each Terminal's id and state; it never sees names, working directories, Tabs or the Mac's name. A Host silent for 25 minutes reads as offline.

**Host token**
The credential a Host reports with. It is exclusive (carries no other scope), is bound to one Host, and can only report that Host's state. Removing the Host or registering it again revokes it.

**Device token**
The credential a paired phone holds. It is exclusive and can only list Hosts and manage the phone's own push registration. Those two endpoints also take an ordinary user token (read to list Hosts, write for push registration), which is what the Android app holds instead.

**Exchange code**
A single-use code, valid for 5 minutes, that the desktop mints with its user token and shows in the pairing QR. The phone trades it for a device token.

**Needs you**
The Terminal state that asks for the user's attention. A move into it can send the phone a push, at most one per Terminal per 60 seconds.
