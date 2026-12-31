{ config, lib, ... }:

{
  programs.bash = {
    enable = true;

    # Loads bash-completion, which auto-sources git's completion script
    # (git checkout/switch/branch <TAB> completes branch names).
    enableCompletion = true;

    historyControl = [ "ignoredups" "ignorespace" ];
    historySize = 10000;
    historyFileSize = 20000;

    shellAliases = {
      ls    = if config.home.homeDirectory == "/Users/${config.home.username}" then "ls -G" else "ls --color=auto";
      ll    = "ls -alF";
      la    = "ls -A";
      l     = "ls -CF";
      grep  = "grep --color=auto";
      vim   = "nvim";
      vi    = "nvim";
      ".."  = "cd ..";
      "..." = "cd ../..";
    };

    sessionVariables = {
      EDITOR = "nvim";
      VISUAL = "nvim";
    };

    # home-manager owns ~/.profile, which drops the line the Nix installer put
    # there to source nix.sh — and bash only reads ~/.profile for login shells
    # anyway, so a plain terminal never got ~/.nix-profile/bin on PATH.
    # bashrcExtra lands at the top of ~/.bashrc, ahead of the (opt-in) tmux exec below.
    bashrcExtra = ''
      case ":$PATH:" in
        *":$HOME/.nix-profile/bin:"*) ;;
        *)
          if [ -e "$HOME/.nix-profile/etc/profile.d/nix.sh" ]; then
            . "$HOME/.nix-profile/etc/profile.d/nix.sh"
          elif [ -e "/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh" ]; then
            # Multi-user (daemon) install. The installer hooks this into /etc/zshrc
            # and /etc/bashrc, but macOS updates overwrite those files and drop the
            # hook, so source it here too. The guard is cleared because an inherited
            # one would make the script a no-op while PATH is still missing.
            unset __ETC_PROFILE_NIX_SOURCED
            . "/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh"
          fi
          ;;
      esac

      # Put Homebrew on PATH (Apple Silicon /opt/homebrew, Intel /usr/local).
      for _brew in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -x "$_brew" ]; then eval "$("$_brew" shellenv)"; break; fi
      done
      unset _brew
    '';

    initExtra = ''
      # Auto-attach to tmux if not already inside a session. Off by default:
      # opt in by setting AUTO_TMUX=1 in the terminal's environment.
      # Skip under IDEs (VSCode, JetBrains/Rider): they spawn a login shell at
      # startup to resolve the shell environment, and `exec tmux` would replace
      # that shell before they capture PATH — leaving them unable to find nix
      # binaries. The `[ -t 1 ]` guard also covers this generically: env probes
      # capture stdout through a pipe, so it is not a tty, whereas a real
      # interactive terminal (including the IDEs' own terminals) keeps one.
      if [ -n "$AUTO_TMUX" ] && command -v tmux &>/dev/null && [ -n "$PS1" ] && [ -t 1 ] && \
         [[ ! "$TERM" =~ screen ]] && [[ ! "$TERM" =~ tmux ]] && \
         [ "$TERM_PROGRAM" != "vscode" ] && [ -z "$VSCODE_RESOLVING_ENVIRONMENT" ] && \
         [ -z "$TMUX" ]; then
        exec tmux
      fi

      # wt: interactive git worktree switcher. Pipes `git worktree list` through
      # fzf and cd's into the chosen worktree (the path is the first field).
      wt() {
        local list sel
        list=$(git worktree list 2>/dev/null) || { echo "wt: not a git repository" >&2; return 1; }
        sel=$(printf '%s\n' "$list" | fzf --prompt='worktree> ' --height=40% --reverse) || return
        [ -n "$sel" ] && cd "''${sel%% *}"
      }
    '';
  };

  programs.zsh = {
    enable = true;

    # Runs compinit; zsh's bundled git completion gives branch-name
    # completion for git checkout/switch/branch <TAB>.
    enableCompletion = true;

    history = {
      size = 10000;
      save = 20000;
      ignoreDups = true;
      ignoreSpace = true;
    };

    shellAliases = {
      ls    = if config.home.homeDirectory == "/Users/${config.home.username}" then "ls -G" else "ls --color=auto";
      ll    = "ls -alF";
      la    = "ls -A";
      l     = "ls -CF";
      grep  = "grep --color=auto";
      vim   = "nvim";
      vi    = "nvim";
      ".."  = "cd ..";
      "..." = "cd ../..";
    };

    sessionVariables = {
      EDITOR = "nvim";
      VISUAL = "nvim";
    };

    # Same PATH fix as bash; .zshenv is read by every zsh, login or not.
    envExtra = ''
      case ":$PATH:" in
        *":$HOME/.nix-profile/bin:"*) ;;
        *)
          if [ -e "$HOME/.nix-profile/etc/profile.d/nix.sh" ]; then
            emulate sh -c '. "$HOME/.nix-profile/etc/profile.d/nix.sh"'
          elif [ -e "/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh" ]; then
            # Multi-user (daemon) install. The installer hooks this into /etc/zshrc
            # and /etc/bashrc, but macOS updates overwrite those files and drop the
            # hook, so source it here too. The guard is cleared because an inherited
            # one would make the script a no-op while PATH is still missing.
            unset __ETC_PROFILE_NIX_SOURCED
            emulate sh -c '. "/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh"'
          fi
          ;;
      esac

      # Put Homebrew on PATH (Apple Silicon /opt/homebrew, Intel /usr/local).
      for _brew in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -x "$_brew" ]; then eval "$("$_brew" shellenv)"; break; fi
      done
      unset _brew
    '';

    # initExtra is deprecated in favour of initContent.
    initContent = ''
      # Auto-attach to tmux if not already inside a session. Off by default:
      # opt in by setting AUTO_TMUX=1 in the terminal's environment.
      # Skip under IDEs (VSCode, JetBrains/Rider): they spawn a login shell at
      # startup to resolve the shell environment, and `exec tmux` would replace
      # that shell before they capture PATH — leaving them unable to find nix
      # binaries. The `[ -t 1 ]` guard also covers this generically: env probes
      # capture stdout through a pipe, so it is not a tty, whereas a real
      # interactive terminal (including the IDEs' own terminals) keeps one.
      if [ -n "$AUTO_TMUX" ] && command -v tmux &>/dev/null && [ -n "$PS1" ] && [ -t 1 ] && \
         [[ ! "$TERM" =~ screen ]] && [[ ! "$TERM" =~ tmux ]] && \
         [ "$TERM_PROGRAM" != "vscode" ] && [ -z "$VSCODE_RESOLVING_ENVIRONMENT" ] && \
         [ -z "$TMUX" ]; then
        exec tmux
      fi

      # wt: interactive git worktree switcher. Pipes `git worktree list` through
      # fzf and cd's into the chosen worktree (the path is the first field).
      wt() {
        local list sel
        list=$(git worktree list 2>/dev/null) || { echo "wt: not a git repository" >&2; return 1; }
        sel=$(printf '%s\n' "$list" | fzf --prompt='worktree> ' --height=40% --reverse) || return
        [ -n "$sel" ] && cd "''${sel%% *}"
      }
    '';
  };

  programs.starship = {
    enable = true;
    enableBashIntegration = true;
    enableZshIntegration = true;
  };

  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
    enableZshIntegration = true;
  };

  programs.fzf = {
    enable = true;
    enableBashIntegration = true;
    enableZshIntegration = true;
    defaultOptions = [ "--height 40%" "--border" "--reverse" ];
  };

  programs.direnv = {
    enable = true;
    enableBashIntegration = true;
    enableZshIntegration = true;
    nix-direnv.enable = true;
  };
}
