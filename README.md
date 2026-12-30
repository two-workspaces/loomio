# Deploy and Host Loomio on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/loomio?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=loomio)

[Loomio](https://github.com/loomio/loomio) is a place for a group to discuss something and decide it: threads with files, proposals, polls and several kinds of vote, and a record of what was decided and why. This template runs the official Loomio 3.23.0 image with its own Postgres and Redis, creates your administrator account on the first boot, and closes sign-up to strangers.

## About Hosting Loomio

**Sign in.** Wait for the first deploy (about two minutes), open the Loomio service's domain and sign in with `ADMIN_EMAIL` and the generated `ADMIN_PASSWORD` from the service's **Variables** tab. Set `ADMIN_EMAIL` to your own address when you deploy: both are used once, on the first boot, and Loomio locks an account for some hours after ten wrong passwords, so an address nobody can guess is better than the default `admin@example.com`. Change the password later in Loomio under your settings.

**Who can join.** Only invited people can make an account, and only an administrator can start a new organization. Set `FEATURES_DISABLE_CREATE_USER` or `FEATURES_DISABLE_CREATE_GROUP` to `false` to open either one. Leave sign-up closed until e-mail works, because new people confirm their address by e-mail.

**Letting people in without e-mail.** Loomio normally sends invitations and sign-in codes by e-mail. Without an SMTP server, an administrator does it by hand:

1. Invite the person's address from the group's members page.
2. Open **Admin > Users**, choose the person and press **Sign in as**. Loomio shows a one-time sign-in link.
3. Send them the link yourself. It works once and expires after 24 hours. They type their name and land in the group.
4. They set a password in their settings, and use it from then on.

Nobody but an administrator can do this. Whoever opens the link is signed in as that person, so send it privately. The same steps help someone who forgot their password, so make a second person an administrator (**Admin > Users > Edit > System admin**) in case you forget yours. The template never writes sign-in codes or links to the deploy log.

**E-mail.** For invitations, notifications and password resets set `SMTP_SERVER`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_AUTH` (for example `plain`) and `NOTIFICATIONS_EMAIL_ADDRESS` (the sender); add `SMTP_USE_SSL=1` for port 465. Railway opens outbound SMTP on the Pro plan and above only. Loomio can also receive replies by e-mail through a separate mail server on port 25; Railway doesn't offer that port, so it is left out. People answer on the website.

**What visitors can see.** Groups you make in the app are Secret unless you choose otherwise: strangers can't see that they exist. (Groups made through the API without a privacy setting are Closed.) Anyone with its address can read a Closed group's name and description, and everything public in an Open group. Visitors can't list the groups on your server unless you set `LOOMIO_RESTRICT_EXPLORE_TO_SIGNED_IN_USERS` to `false`.

## Common Use Cases

- A board, co-op or association that decides between meetings and keeps the record
- Proposals with agree, abstain, disagree and block, and a closing date
- Score, ranked-choice and time polls for a club, team or housing group
- Discussing a document together, with notes edited by several people at once

## Dependencies for Loomio Hosting

- Postgres (included, private)
- Redis (included, private: cache and live updates)

### Deployment Dependencies

- [Loomio on GitHub](https://github.com/loomio/loomio)
- [Loomio user manual](https://help.loomio.com/)
- [Template source on GitHub](https://github.com/two-workspaces/loomio)

### Implementation Details

- **Three services.** Loomio, Postgres and Redis. Loomio's container runs the web app, live updates, collaborative editing and the background worker (notifications, closing polls). Upstream runs the worker separately, but both need the same uploaded files and a Railway volume belongs to one service.
- **Your data:** groups, threads and votes are in Postgres on its volume; uploaded files are on the Loomio service's volume at `/data`. Redeploys and upgrades keep both. Redis holds nothing that has to last.
- **Uploads:** up to 100 MB per file (`FILE_UPLOAD_MAX_MB`). When the volume is full, uploads, image previews and creating groups fail with "Internal Server Error": watch the volume's size and enlarge it in its settings in time.
- **File previews** (images, PDF, video) are made inside the app. Upstream's optional separate sandbox for this doesn't start on Railway, so previews of uploaded files have less isolation here. Keep this in mind if you open sign-up to strangers.
- **Secrets generated:** the administrator's password, the key that signs sessions and file links, and the Postgres and Redis passwords at deploy; the key pair for browser notifications on the first boot (kept on the volume). Keep `SECRET_KEY_BASE`: changing it signs everyone out and breaks file links.
- **A clear page instead of a crash loop:** if a variable is missing or malformed, the volume is missing, Postgres or Redis can't be reached, or the service has too little memory, the domain shows a page that says what to fix.
- **Custom domain:** add it to the Loomio service and set `CANONICAL_HOST` to your host name, without `https://`.
- **Switches:** `false`, `0`, `no`, `off` and an empty value all turn a Loomio switch off here. In plain Loomio any value turns it on.
- **Memory:** the Loomio service uses about 0.5 GB at rest and 0.7 GB under load, and needs a limit of 1 GB or more; under 900 MB it shows a notice page instead of starting. Postgres uses about 0.1 GB and Redis 0.05 GB. Tested with every service capped at 1 GB, and Postgres and Redis at 0.5 GB, under load with no out-of-memory kill. Altogether expect about 0.6–0.9 GB, roughly $7–10 a month on Railway's usage pricing.
- **Upgrades:** the template pins a Loomio release. New releases are tested and pushed to the template's repository, and Railway offers them to your deploys as an update; migrations run on the next boot.
- **Upgrading from 3.19:** make a backup of the Postgres volume first. The upgrade changes the database, and Loomio 3.19 can't add comments or show tasks on it afterwards. Then look through **Admin > Users** for administrators you don't recognize: before 3.22.0, a new member could [make themselves one through a comment](https://github.com/loomio/loomio/security/advisories/GHSA-23qx-fm5r-fc36). Tasks are called checklists now, and the due date and reminder of an open task are written in its text. Polls made through the API stay drafts unless you send `open_now: true`.

## Why Deploy Loomio on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying Loomio on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.

---

This is an independent community template, not affiliated with or endorsed by Loomio Cooperative Limited; Loomio is its registered trademark. Loomio is licensed under the GNU AGPL-3.0 (if you change its code and offer it to others over a network, publish your changes); the template's own files are MIT.
