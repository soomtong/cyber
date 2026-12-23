---
name: cyber-lang
description: Write, run, check and fix Cyber (.cy) scripts with the `cyber` CLI. Use when a task touches .cy files, asks for a Cyber script, replaces a Python, Perl or shell script with Cyber, or needs a Cyber compile error or panic explained.
---

# Cyber

<!-- Lines that start with {{release}} are kept in the tree that `cyber doc --skill` writes, lines that start with {{source}} only in skills/cyber-lang/SKILL.md of the repository. {{version}} is the version of `cyber`. -->
{{release}}This skill matches Cyber {{version}}. If `cyber version` prints another version, write the skill of that version with `cyber doc --skill <dir>`, or trust `cyber doc`: the compiler and its built-in manual win over this file.
{{source}}This copy is built from the source of Cyber. The `references/` files of the table at the end are only in the tree that `cyber doc --skill <dir>` writes: install Cyber, then run it with your skills directory (for example `.claude/skills`) to get the skill of your version. A `cyber` up to 0.5.14 has no `--skill` and no `cyber check`: read `cyber doc --for-agents` instead, and check a script by running it. The compiler and its built-in manual win over this file.

Without `cyber`, install it first:

```bash
curl -fsSL https://raw.githubusercontent.com/soomtong/cyber/master/install.sh | bash
```

{{guide}}

## Where to read next

| Topic | Read |
| --- | --- |
| Python habits that differ, features Cyber does not have | `references/python.md` |
| Methods of `str`, `[]T` and `Map`, sorting | `references/methods.md` |
| Modules: files and processes (`os`), `json`, `csv`, `http`, `regex`, `time` ... | `references/modules.md`, then `cyber doc --api <module>` |
| `?T`, `!T`, `try`, references and borrows | `references/ownership.md` |
| A compile error or panic whose message does not say the fix | `references/errors.md` |
| Whole programs for common tasks: files, arguments, other programs, JSON, CSV, logs, HTTP, threads | `references/recipes.md`, then `references/examples.md` for the language |
| Any other topic of the language | `references/topics.md` (the section ids of the manual), then `cyber doc <id>` |
