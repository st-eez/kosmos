# Kosmos

Before changing a component, read its doc, listed in [docs/README.md](docs/README.md).
Comments keep only what the code can't show: macOS behavior found by probes, ordering constraints, measured costs, and a ceiling with its upgrade path, each in a line or two that points to the component doc.
Open work lives in [docs/backlog.md](docs/backlog.md): take an item out when it lands, and add new work there.

## Proof and workflow

- Work in a git worktree (`git worktree add ~/.worktrees/kosmos/<name> -b <branch> main`). The `.githooks/pre-commit` hook refuses commits directly in the main checkout.
- Configure hooks once per clone: `git config core.hooksPath .githooks`.
- Run `bin/check` before every commit and merge: strict Swift 6 build with warnings-as-errors, unit tests, `script/check-app-worker.sh`, SwiftLint, Periphery dead-code scan, `bin/lint` repository rules, and `steez surface .` doc surface.
- For live desktop verification of runnable changes, follow [.agents/skills/verify/SKILL.md](.agents/skills/verify/SKILL.md).
- Steve permits agents to merge finished branches into `main` and to push `main` to `origin` without asking first once `bin/check` passes and independent review is done.
- Install Kosmos from `main` with every change committed. Install anything else only with `script/install.sh --prototype`, once Steve agrees, and tell him it is a prototype.
