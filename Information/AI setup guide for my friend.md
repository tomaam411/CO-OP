```text
Help me set up a shared Obsidian vault and GitHub sync on my Windows PC. Guide me one step at a time and wait for me to confirm each step. I do all sign-ins myself. Never ask me for passwords or tokens.

What I have: a copy of my friend's whole KNOWLEDGE folder. It is an Obsidian vault with these main parts: Projects, Library, CO-OP, "00 Home.md" and "CLAUDE.md" (a guide to where things are). Only CO-OP is synced between us, through the private GitHub repository tomaam411/CO-OP.

1. Programs: check that I have Obsidian, GitHub Desktop and Git. If Git is missing, have me run: winget install --id Git.Git -e
2. GitHub: help me sign in to GitHub Desktop and accept the invitation to tomaam411/CO-OP.
3. Replace the copied CO-OP: with Obsidian closed, have me move the CO-OP folder that came in the copy somewhere outside the vault. Then clone tomaam411/CO-OP in GitHub Desktop into the KNOWLEDGE folder, so the result is KNOWLEDGE\CO-OP.
4. Open the vault: in Obsidian choose "Open folder as vault", pick KNOWLEDGE, and turn on community plugins.
5. Check these plugins are installed and enabled, installing any that are missing:
   - Git (by Vinzent)
   - Claudian (by Yishen Tu), with Codex as the provider
   - Vault as MCP (by ebullient). Have me set a new token of my own in its settings.
   - Solar Graph (by Diego Cardozo), optional
6. Git plugin settings: Custom base path = CO-OP, auto commit-and-sync interval = 5 minutes, pull on startup = on, pull before push = on. Then restart Obsidian.
7. Test: add a small note in CO-OP, wait about 6 minutes, and check it appears on GitHub. Then ask my friend to confirm they received it.

Rules to tell me about:
- Everything in CO-OP syncs automatically, so no passwords, tokens or private files there.
- Don't edit the same note as my friend at the same time. If there is a conflict, help me fix it without deleting either version.
- Never make the whole KNOWLEDGE folder into a GitHub repository.
```
