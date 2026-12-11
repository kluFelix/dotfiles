HISTFILE=~/.zsh_history
SAVEHIST=100000
HISTSIZE=100000
setopt SHARE_HISTORY HIST_IGNORE_ALL_DUPS HIST_EXPIRE_DUPS_FIRST HIST_REDUCE_BLANKS EXTENDED_HISTORY

eval "$(direnv hook zsh)"

for zsh_autosuggestions in \
    /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
    /usr/share/zsh-contrib/zsh-autosuggestions/zsh-autosuggestions.zsh \
    "$HOME/.local/share/zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
do
    if [[ -f $zsh_autosuggestions ]]; then
        source $zsh_autosuggestions
        ZSH_AUTOSUGGEST_STRATEGY=(history)
        ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'
        break
    fi
done

# prompt that updates after direnv runs
set_prompt() {
    # check for Python virtual environment
    if [[ -v VIRTUAL_ENV || -v CONDA_DEFAULT_ENV ]]; then
        local prompt_marker="%F{green}>%f"
    else
        local prompt_marker=">"
    fi

    # check for direnv and nix shell
    if [[ -v DIRENV_DIR ]]; then
        # direnv prompt
        export PROMPT="%B%n@%m:%F{yellow}%~%f $prompt_marker %b"
    elif [[ -v IN_NIX_SHELL ]]; then
        # nix shell prompt
        export PROMPT="%B%n@%m:%F{cyan}%~%f $prompt_marker %b"
    else
        # normal prompt
        export PROMPT="%B%n@%m:%F{blue}%~%f $prompt_marker %b"
    fi
}
autoload -Uz add-zsh-hook
add-zsh-hook precmd set_prompt

# interactive shells get a tmux; over ssh reuse one named session
if [[ $- == *i* ]] && command -v tmux >/dev/null && [[ -z "$TMUX" ]]; then
    if [[ -n "$SSH_TTY" ]]; then
        tmux attach-session -t ssh_tmux || tmux new-session -s ssh_tmux
    else
        tmux
    fi
fi

alias ll='ls -lah --color=auto'
export EDITOR=nvim

# openshell: run things inside the sandbox, in *this* directory. Optional: without
# openshell installed the function is not defined, so nothing shadows a real command.
#   sbx               -> shell in the sandbox, at $PWD
#   sbx pi            -> straight into a harness (also: sbx opencode, sbx rg, sbx -- git status)
#   SBX=other sbx ... -> pick a different sandbox (default: dev-sandbox, see build-sandbox.sh)
# The sandbox's home is /sandbox and ~/dev, ~/sbx, ~/dotfiles, ~/.config/nixos are
# mounted there, so run sbx from inside one of those: $PWD is mapped accordingly.
if command -v openshell >/dev/null; then
    sbx() {
        local name="${SBX:-dev-sandbox}"
        # Map $PWD into the sandbox's /sandbox home. Only the mounted roots map to
        # something that exists in there; anywhere else under $HOME (or outside it)
        # would name a path the sandbox has never seen.
        local wd rel mounted=0
        for rel in dotfiles dev sbx .config/nixos; do
            [[ $PWD == "$HOME/$rel" || $PWD == "$HOME/$rel"/* ]] && mounted=1 && break
        done
        if [[ $PWD == "$HOME" || $mounted == 1 ]]; then
            wd="${PWD/#$HOME//sandbox}"
        else
            wd="/sandbox"
            echo "sbx: $PWD is not one of the mounted directories (~/dotfiles, ~/dev, ~/sbx, ~/.config/nixos) — starting in /sandbox instead" >&2
        fi

        if (( $# == 0 )); then
            openshell sandbox exec "$name" --workdir "$wd" -- bash -l
        else
            openshell sandbox exec "$name" --workdir "$wd" -- "$@"
        fi
    }
fi

# must be sourced last
typeset -A ZSH_HIGHLIGHT_STYLES
ZSH_HIGHLIGHT_STYLES[command]=fg=green
ZSH_HIGHLIGHT_STYLES[builtin]=fg=green

for zsh_syntax_highlighting in \
    /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
    "$HOME/.local/share/zsh/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
do
    if [[ -f $zsh_syntax_highlighting ]]; then
        source $zsh_syntax_highlighting
        break
    fi
done
