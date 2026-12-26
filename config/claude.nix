{ lib, config, ... }:

let
  claudeHome = "${config.home.homeDirectory}/.claude";

  # PreToolUse(Bash) guard. Claude may only create tmux sessions/windows whose
  # name starts with "claude-", so an unprefixed session is always the user's
  # own and Claude knows not to touch it. See dotfiles/claude/CLAUDE.md.
  tmuxPrefixHook = "${claudeHome}/hooks/tmux-claude-prefix.sh";

  # PreToolUse(Bash) auto-approver. dotfiles/claude/instructions.md tells Claude
  # to keep the tmux window name in sync with what it is working on; without
  # this every rename would stop for a permission prompt, which defeats the
  # point. Scoped to exactly `tmux rename-window` — everything else falls
  # through to the normal permission flow.
  tmuxRenameHook = "${claudeHome}/hooks/approve-tmux-rename.py";

  # SessionStart hook from `herdr integration install claude`, which cannot run
  # here because it writes into the read-only settings.json. It tells herdr
  # which Claude session runs in which pane, and exits at once outside herdr.
  # dotfiles/claude/hooks/herdr-agent-state.sh is a verbatim copy of what herdr
  # installs: to refresh it after a herdr upgrade, run the install with
  # HOME pointed at an empty dir and copy the script back.
  herdrHook = "${claudeHome}/hooks/herdr-agent-state.sh";

  # Claude Code reads env vars from settings.json's `env` block on startup.
  # CLAUDE_CODE_DISABLE_MOUSE_CLICKS turns off click / click-drag / click-to-
  # expand handling (so the terminal's native text selection works again) while
  # leaving mouse-wheel scrolling intact. Only takes effect in the fullscreen
  # renderer (`/tui fullscreen` or CLAUDE_CODE_NO_FLICKER=1).
  # ADHD mode rules. Inlined into ~/.claude/CLAUDE.md so they are in context
  # in every session: the skill is marked disable-model-invocation, so Claude
  # cannot load it itself and an instruction to "invoke the skill" does nothing.
  adhdRules = builtins.readFile ../dotfiles/claude/adhd-mode.md;
  adhdSkillHeader = ''
    ---
    name: i-have-adhd
    description: 'Shape output for a reader with ADHD: lead with the next action, number multi-step work, restate state across turns, suppress tangents, give specific time estimates, make wins visible. Invoke with /i-have-adhd; stays on until "stop adhd mode".'
    disable-model-invocation: true
    license: MIT
    metadata:
      tags: "ADHD, Output Style, Productivity, Formatting"
      category: "productivity"
    ---

  '';

  settings = {
    env = {
      CLAUDE_CODE_DISABLE_MOUSE_CLICKS = "1";
      # Inside tmux Claude Code falls back to 256 colours, which flattens a
      # skin's palette into near-misses. The terminal (Ghostty) and tmux both
      # pass 24-bit colour through, so tell it to emit truecolor there too.
      CLAUDE_CODE_TMUX_TRUECOLOR = "1";
    };
    # Plugin marketplaces registered on every machine. `/plugin marketplace
    # add` would normally write these into ~/.claude/settings.json, but that
    # file is a read-only Nix symlink here — so they are declared instead.
    # Keyed by the marketplace's own `name` from its .claude-plugin/
    # marketplace.json, NOT by the repo name (they differ for most of these).
    #
    # Registering a marketplace only makes its plugins browsable in `/plugin`;
    # nothing is installed until it is enabled. `autoUpdate` is left unset so
    # the per-marketplace toggle in `/plugin` stays the user's to flip.
    extraKnownMarketplaces = {
      # Anthropic's curated directory (100+ first- and third-party plugins).
      # It auto-registers in interactive sessions anyway; listed explicitly so
      # a fresh machine is deterministic.
      claude-plugins-official = {
        source = {
          source = "github";
          repo = "anthropics/claude-plugins-official";
        };
      };
      # Plugins bundled with Claude Code itself: code-review, pr-review-toolkit,
      # commit-commands, feature-dev, hookify, plugin-dev, agent-sdk-dev, ...
      claude-code-plugins = {
        source = {
          source = "github";
          repo = "anthropics/claude-code";
        };
      };
      # Anthropic's official Agent Skills: document-skills (pdf/docx/xlsx/pptx),
      # claude-api, example-skills.
      anthropic-agent-skills = {
        source = {
          source = "github";
          repo = "anthropics/skills";
        };
      };
      # Jesse Vincent's Superpowers — brainstorming/TDD/debugging skill suite,
      # episodic memory, Chrome driving.
      superpowers-marketplace = {
        source = {
          source = "github";
          repo = "obra/superpowers-marketplace";
        };
      };
      # wshobson/agents — 94 plugins' worth of subagents and workflows.
      claude-code-workflows = {
        source = {
          source = "github";
          repo = "wshobson/agents";
        };
      };
      # Composio's community list — 24 plugins (frontend-design, artifacts-
      # builder, connect-apps, ...).
      awesome-claude-plugins = {
        source = {
          source = "github";
          repo = "composio-community/awesome-claude-plugins";
        };
      };
      # VoltAgent's subagent packs, grouped by domain (lang, infra, qa-sec, ...).
      voltagent-subagents = {
        source = {
          source = "github";
          repo = "VoltAgent/awesome-claude-code-subagents";
        };
      };
      # Added by hand earlier; kept here so it survives a fresh machine.
      dotnet-agent-skills = {
        source = {
          source = "github";
          repo = "dotnet/skills";
        };
      };
      # hellosverre's Claude Code mods. Ships `skins` (tool rows, diff/table/
      # Mermaid cards, usage band, 16 themes, /skin to swap them live) and
      # points at three more plugins hosted in their own repos: redgreen,
      # smart-compact, mod-store. Needs Claude Code 2.1.287 or later.
      hellosverre-mods = {
        source = {
          source = "github";
          repo = "hellosverre/claude-skins";
        };
      };
    };
    # Plugins actually turned on. `/plugin install` would write this into
    # ~/.claude/settings.json, which is a read-only Nix symlink here, so the
    # enable has to be declared instead. Keyed "<plugin>@<marketplace>"; the
    # marketplace must also appear in extraKnownMarketplaces above. Claude Code
    # clones/installs an enabled plugin on next startup if it is not cached yet
    # (the cache under ~/.claude/plugins/ stays mutable, unmanaged state).
    #
    # dotnet-agent-skills ships 16 plugins (dotnet, dotnet-aspnetcore,
    # dotnet-msbuild, dotnet-test, ...); add more lines here as needed.
    enabledPlugins = {
      # Microsoft's AI/ML skills for .NET: technology selection, LLM
      # integration, agentic workflows, RAG, MCP, ML.NET.
      "dotnet-ai@dotnet-agent-skills" = true;
      # Redraws the TUI: tool rows with icons and timings, edits as diff
      # cards, tables/code/Mermaid as cards, a live usage band. `/skin` picks
      # a theme; `/skin off` falls back to Claude Code's own drawing.
      "skins@hellosverre-mods" = true;
    };
    # Status line shown at the bottom of the Claude Code TUI, rendered by
    # oh-my-posh's built-in `claude` segment.
    statusLine = {
      type = "command";
      command = "oh-my-posh claude";
      padding = 0;
    };
    hooks = {
      SessionStart = [
        {
          matcher = "^(startup|resume|clear|compact|fork)$";
          hooks = [
            {
              type = "command";
              command = "bash '${herdrHook}' session";
              timeout = 10;
            }
          ];
        }
      ];
      PreToolUse = [
        {
          matcher = "Bash";
          hooks = [
            {
              type = "command";
              command = tmuxPrefixHook;
              timeout = 5;
              statusMessage = "Checking tmux session name";
            }
            {
              type = "command";
              command = tmuxRenameHook;
              timeout = 5;
              statusMessage = "Auto-approving tmux rename-window";
            }
          ];
        }
      ];
      # Fire a native macOS notification (with sound) when Claude finishes
      # responding. The Stop hook runs when the turn ends (including /clear,
      # resume, and compact). `|| true` keeps a failed osascript from surfacing
      # as a hook error in the TUI.
      Stop = [
        {
          hooks = [
            {
              type = "command";
              command = "osascript -e 'display notification \"Claude has finished responding\" with title \"Claude Code\" sound name \"Glass\"' 2>/dev/null || true";
            }
          ];
        }
      ];
    };
  };
in
{
  # Declarative ~/.claude. Like the other generated dotfiles (gitconfig,
  # .tmux.conf) these are read-only symlinks into the Nix store — edit this
  # module or the files under dotfiles/claude/ and re-run `make home`, not the
  # copies in $HOME.
  #
  # Deliberately per-file rather than a wholesale symlink of ~/.claude: Claude
  # Code writes its own state there (sessions/, projects/, history.jsonl,
  # plugins/), which must stay mutable.
  home.file = {
    ".claude/settings.json".text = lib.generators.toJSON { } settings;

    # Global preferences injected into every session's context. instructions.md
    # is concatenated in rather than kept separate: Claude Code only auto-loads
    # CLAUDE.md, so a standalone ~/.claude/instructions.md would never be read.
    # It is still linked below so the path exists as its own file.
    ".claude/CLAUDE.md".text =
      builtins.readFile ../dotfiles/claude/CLAUDE.md
      + "\n"
      + builtins.readFile ../dotfiles/claude/instructions.md
      + "\n"
      + adhdRules;

    ".claude/instructions.md".source = ../dotfiles/claude/instructions.md;

    # Personal slash commands. Linked per-file rather than symlinking the whole
    # commands/ directory, so a plain file dropped in ~/.claude/commands by hand
    # still works (same reason neovim is linked per-file).
    ".claude/commands/pr-triage.md".source =
      ../dotfiles/claude/commands/pr-triage.md;
    ".claude/commands/review-open-prs.md".source =
      ../dotfiles/claude/commands/review-open-prs.md;
    ".claude/commands/adversarial-review.md".source =
      ../dotfiles/claude/commands/adversarial-review.md;
    ".claude/commands/cleanup-workspaces.md".source =
      ../dotfiles/claude/commands/cleanup-workspaces.md;

    ".claude/skills/grill-me/SKILL.md".source =
      ../dotfiles/claude/skills/grill-me/SKILL.md;
    # Architect grills me into a spec, manager dispatches tasks to worker agents.
    ".claude/skills/software-factory/SKILL.md".source =
      ../dotfiles/claude/skills/software-factory/SKILL.md;

    # Kept as a skill too, so /i-have-adhd still turns the mode back on after
    # a "stop adhd mode". Same body as the copy inlined into CLAUDE.md above.
    ".claude/skills/i-have-adhd/SKILL.md".text = adhdSkillHeader + adhdRules;

    # Azure DevOps helpers the slash commands shell out to by absolute path.
    ".claude/scripts/ado-pr.sh" = {
      source = ../dotfiles/claude/scripts/ado-pr.sh;
      executable = true;
    };
    ".claude/scripts/ado-review.sh" = {
      source = ../dotfiles/claude/scripts/ado-review.sh;
      executable = true;
    };
    ".claude/scripts/pr-test-evidence.sh" = {
      source = ../dotfiles/claude/scripts/pr-test-evidence.sh;
      executable = true;
    };
    # Leftover reaper. The review routines declare every worktree, scratch dir
    # and tmux session they create to it, so a run that is interrupted before
    # its cleanup phase is still cleaned up -- by the next run, once the
    # leftovers are a day old.
    # PR watcher for the software-factory skill: polls GitHub with one GraphQL
    # call and exits only when a factory PR changes, so no model tokens are
    # spent on polls that find nothing.
    ".claude/scripts/factory-pr-watch.sh" = {
      source = ../dotfiles/claude/scripts/factory-pr-watch.sh;
      executable = true;
    };
    ".claude/scripts/claude-sweep.sh" = {
      source = ../dotfiles/claude/scripts/claude-sweep.sh;
      executable = true;
    };
    # Planner for the scheduled review-open-prs-sweep task: lock, seen-state,
    # queue and Copilot gate in one call, so a run with nothing new costs one
    # tool call instead of several per queued PR.
    ".claude/scripts/review-sweep.sh" = {
      source = ../dotfiles/claude/scripts/review-sweep.sh;
      executable = true;
    };

    ".claude/hooks/tmux-claude-prefix.sh" = {
      source = ../dotfiles/claude/hooks/tmux-claude-prefix.sh;
      executable = true;
    };
    ".claude/hooks/approve-tmux-rename.py" = {
      source = ../dotfiles/claude/hooks/approve-tmux-rename.py;
      executable = true;
    };
    ".claude/hooks/herdr-agent-state.sh" = {
      source = ../dotfiles/claude/hooks/herdr-agent-state.sh;
      executable = true;
    };
  };
}
