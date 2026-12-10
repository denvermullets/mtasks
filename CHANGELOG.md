<!-- last-sha: 19bc1f53aa42817ec2e395ad291019709d739cfa -->
# What's new

## 2026-12-10
- **Link issues across teams.** Issues on different teams can now block, relate to, or duplicate each other, as long as your team can reach both. Dependency maps follow those links into other teams and show issues you can't open as muted identifiers.
- **Phone app live updates.** The Android app can now open a live session and get updates as they happen.
- **Fixes.** The project chip on dashboards displays correctly again.

## 2026-12-09
- **Pair your phone.** Pairing a phone with a code can now give it its own full sign-in token, named after the device, and an app can sign itself out by revoking its token.
- **Under the hood.** Refreshed dependencies and cleared a code warning.

## 2026-12-07
- **"Needs you" push notifications.** Groundwork for the phone app: connected machines can report their status, and your phone gets a push notification when one needs your attention.

## 2026-12-05
- **Projects shared across teams.** Issues can now belong to another team's project. They show up on that project's page, filters, group-by, dashboards, dependency map, notifications, and comment feed, labeled as `KEY · Name`. A new "Other teams ›" option in the project picker lets you choose them, and the same picker is used for new issues, the sidebar, cards, and repeatable issues.
- **Working on cross-team issues.** Members of the project's team can open and edit these issues, using the issue's own team's lanes, labels, and assignees. Related issues you can't open appear as plain identifiers. If an issue leaves a project, anyone who loses access is unassigned.
- **Notifications for new issues.** Team admins are now told when issues are created, with bursts of new issues combined into one notification. Being assigned or reassigned also sends a clearer notification.
- **Fixes.** Creating an issue with an invalid lane, label, assignee, or parent now shows an error instead of failing silently, and the "New issue" link shows a pointer cursor.
- **Under the hood.** The API supports cross-team projects too. Docs and architecture notes were updated.

## 2026-11-22
- **Under the hood.** Upgraded Ruby, refreshed dependencies, and updated docs.

## 2026-11-08
- **Sub-issues.** Break an issue into sub-issues. You can create or attach them from the issue page, see the full tree there and on the dependency map, and manage them over the API.
- **Under the hood.** Upgraded Ruby and refreshed dependencies.

## 2026-11-06
- **Team roles and sidebar groups in the API.** The API now reports your role on each team, your sidebar groups, and your team order, and lets you collapse or expand sidebar groups.

## 2026-10-30
- **A much bigger API.** The API now covers recurring issues, dashboards and their groups, saved views, notifications, labels, attachments on issues, projects, and comments, deleting issues and comments, moving issues between teams, and issue and project activity history.
- **Faster syncing for apps.** API clients can ask for only what changed since their last sync, page through large issue lists, skip unchanged lane, label, and member lists, and find out what was deleted.
- **Under the hood.** Refreshed dependencies, ran database updates, added agent skills, and cleared a code warning.

## 2026-10-08
- **Dashboards hide finished work.** Done and cancelled issues no longer show up on dashboards.

## 2026-10-07
- **Accurate project progress.** Project views and progress charts now update correctly as issue statuses change.

## 2026-10-03
- **API tokens limited to chosen teams.** API tokens can now be restricted to a set of teams, and that limit applies everywhere.
- **Hourglass connections per team.** Hourglass is now connected team by team instead of across the whole workspace, and each connection gets its own webhook URL.
- **Under the hood.** Added tests that check teams and servers stay isolated from each other.

## 2026-10-02
- **Under the hood.** Updated the Vektis analytics connection and refreshed dependencies.

## 2026-10-01
- **Dashboard improvements.** Dashboard groups can be dragged into a new order, cancelled issues are hidden, and several smaller dashboard fixes landed.

## 2026-09-30
- **Group teams in the sidebar.** Put your teams into your own collapsible groups in the sidebar.
- **Lane categories.** Lanes now have a category, and the project dependency map uses it.

## 2026-09-27
- **Dashboard labels.** Dashboard groups can now filter by label, and the new-group dialog has been redesigned.
- **Under the hood.** Cleared a code warning.

## 2026-09-26
- **Dependency map.** A new page lays out how issues connect to each other, and dependency lines on the board can be toggled from display options or with a keyboard shortcut. Projects get their own dependency graph too.
- **Due dates on issues.** Issues can now have their own due dates, and dashboards use them alongside project due dates.
- **Settings, reorganized.** Pick which page you land on after logging in, find your personal settings on their own page, and use a redesigned team settings page where lanes can be dragged into order. Lane colors are gone.
- **New issues are yours by default.** Issues are now assigned to whoever creates them.
- **Saved views.** Save a set of filters as a view, find it in the sidebar, and pick it as your home page.
- **Paste images.** Paste images straight into issues, descriptions, and comments.
- **Right-click menu.** Right-click an issue for quick actions.
- **Fixes.** Scrolling headers stay in place, nested comment replies work properly, and issue dependencies got some tweaks.

## 2026-09-25
- **Richer issue relationships.** Issues can now block, relate to, or duplicate each other — on the web and over the API — and circular chains are caught before they're saved.
- **Filter for issues with no project.** A new filter option finds issues that haven't been put in a project yet.

## 2026-09-24
- **Dashboards.** Build your own dashboards out of groups that pull issues from the teams and projects you pick, filtered and sorted however you like. Groups show only your assigned issues by default, there's a search box to narrow things down, and new dashboards walk you through setup instead of starting blank.

## 2026-09-23
- **Repeatable issues.** Set up issues that recreate themselves on a schedule, with a new time zone setting so they land when you expect.
- **Fixes.** Adding several attachments (or canceling a second image) no longer drops files, completed projects stay out of issue lists, sections that wouldn't scroll now do, and back links follow where you actually came from.

## 2026-08-28
- **Vektis product analytics.** Connect a team to your Vektis account from a new Analytics page in team settings to send that team's usage events to your Vektis dashboard. That covers activity in the app and over the API. Each team is set up separately, and nothing is tracked until you turn it on.
- **Under the hood.** Upgraded to Ruby 4.0.6 and refreshed dependencies, including the image processing libraries. Also retired the old Docker setup and tightened up the CI and pre-commit checks.

## 2026-08-11
- **Groundwork for usage analytics.** Laid the foundation for Vektis tracking between Jul 31 and Aug 11: setup and configuration, then tracking for how the board, filters, search, keyboard shortcuts, display options, notifications, and image viewer are used.

## 2026-07-29
- **Under the hood.** Updated Rails and other dependencies.

## 2026-07-11
- **Link more than one Hourglass channel.** A project can now hold multiple Hourglass links, and you can add or remove them from the integration settings page.
- **Hover cards in more places.** Issue references in the activity feed now show the same preview card as everywhere else, with a status icon next to the label.
- **Board fixes.** Hovering a card and using a hotkey no longer assigns the wrong issue, and clickable elements show the hand cursor again.
- **More fixes.** Search and issue pickers understand issue IDs, status icons appear on issue references in descriptions and comments, choosing a theme now simply saves it, and GitHub pull requests move issues between lanes more reliably.
- **Under the hood.** The test suite now runs before every commit, and comment handling has more test coverage.

## 2026-07-09
- **Set priority from the board.** Priority now has its own picker, reachable by hovering a card and hitting the shortcut key, and the card updates the moment you pick.
- **Peek at linked issues.** Hover any linked issue or project reference — in a description, a comment, or a dependency list — and a card previews it without navigating away.
- **Move issues between teams.** An issue can now be handed off to a different team from the sidebar or edit page, and it picks up a new identifier on the way.
- **Copy an MCP prompt.** Issue pages have a copy button that grabs a one-line prompt naming the team, project, and issue, so an AI assistant can pull the issue down over MCP instead of you pasting it in. API responses also now include dependency record IDs.
- **Fixes.** Completed projects stay out of the roadmap modals, completed issues can be hidden from a project's issue list, project issues come pre-sorted, dependencies render on issue pages again, board pickers no longer stutter the browser, and logging in drops you on your board instead of the landing page.

## 2026-06-21
- **Under the hood.** Updated the CI pipeline to the latest GitHub checkout action.

## 2026-05-29
- **Reorder your teams.** A new settings page lets you drag to reorder the teams in your sidebar, separated into teams you own and teams you've joined.
- **Hourglass integration.** Connect projects and issues to Hourglass and keep them in sync both ways — comments, status updates, and messages flow between the two apps in real time, with links to jump straight between them.
- **Clearer team roles.** The sidebar and permissions now do a better job of reflecting who owns, administers, or just belongs to each team.

## 2026-04-27
- **Changelog page.** New in-app changelog so you can see what's shipped recently without leaving the app.
- **Markdown everywhere.** Issues, projects, and comments now render markdown — code blocks, lists, links, and formatting all work.
- **@mention teammates.** Type `@` in an issue or comment to tag a teammate.
- **Themes and fonts.** Pick a color theme (including light mode) and a font style from settings.
- **Better filtering.** Project filters opened up into a menu, plus a "created by" filter, hide-completed-projects-by-default, and a pile of fixes for broken filter queries.
- **Polish round.** Notifications mark themselves read when clicked, cmd+enter submits comments, the header gets a quick "new issue" button, and roadmaps/issues/projects got mobile tweaks.

## 2026-04-22
- **Roadmaps.** New roadmap view lays projects across lanes, with support for multiple projects per lane.
- **CSV export.** Pull your issues out as CSV.
- **Search.** Hit the hotkey to search issues by title and description.
- **GitHub PR automation.** Build rules that move issues automatically based on PR events. Branch-name detection picks up issue shortcodes case-insensitively.
- **API tokens.** Expanded scopes and permissions for API tokens.

## 2026-04-10
- **Issue references.** Type an issue shortcode in any comment or description to autocomplete and link to it. Referenced issues render as inline cards.
- **Comment count on issues.** See at a glance how many comments an issue has.
- **Delete your comments.** Remove a comment you posted (and its notifications go with it).
- **Faster everywhere.** Heavier queries moved to background jobs and many views now render more optimistically.
- **Invite status.** Admins can see whether team invites are pending or accepted.

## 2026-04-03
- **Projects.** New project pages with status, priority, labels, sorting, hotkeys, and a basic velocity chart.
- **File attachments.** Attach files to issues and projects.
- **Blocking issues.** Mark issues as blocking or blocked-by others; the relationships stay in sync as status changes.
- **MCP integration.** Blocking, projects, labels, and comments are now exposed over MCP so AI assistants can work with your tasks.
- **Mobile pass.** A bunch of style tweaks across issues and projects on small screens.

## 2026-02-28
- **Notifications drawer.** A drawer surfaces what changed across your team, backed by full activity history.
- **Avatar colors.** Pick a color for your avatar.
- **Archive teams.** Archive teams you're no longer using.
- **Done means done.** "Completed" issues now consistently track the Done column, with a migration to backfill existing data.

## 2026-01-31
- **Team members.** Invite teammates into your team.
- **Auto-growing inputs.** Comment and description inputs now scale with your text.
- **No more full-page refreshes.** Issue interactions stay snappy via Turbo.

## 2026-01-11
- **Threaded comments.** Replies nest under the comment they're replying to.
- **Better comment input.** Scroll through long threads, and cmd+enter submits.
- **Mobile polish.** Landing page and issue view cleaned up on phones.
- **Board sorting fix.** Empty columns no longer break the board's column order.

## 2026-01-03
- **Cmd+K shortcuts modal.** Hit cmd+k to see the keyboard shortcut cheat sheet.
- **Collapsible columns.** Collapse rows in both board and list views.
- **Quick status changes.** Press `S` on an issue to change its status.
- **My Issues view.** A view that actually shows just the issues assigned to you.
- **"+" buttons everywhere.** Create a new issue directly from any board column or list view.

## 2025-12-28
- **Milestones.** Group issues into milestones, with hotkey support.
- **GitHub app integration.** Connect your GitHub workspace — comments sync, and a single installation can serve multiple teams.
- **Create new teams.** Spin up additional teams from settings.
- **Press L to label.** Quickly add labels from list view with the `L` hotkey.

## 2025-12-21
- **Display options.** Swap between board and row views, with sort and toggle settings that remember themselves per view.
- **Bulk labels.** Create and select labels in bulk.
- **Team settings.** Manage and reorder lanes from team settings.
- **Sub-grouping in lanes.** Lanes can be sub-grouped.
- **Landing page.** First pass at a marketing landing page.

## 2025-12-14
- **Hello, world.** Initial release: auth, team scoping, board and list views, issue creation with priority/lane/owner/project/labels, comments on issues, and CSV import.
