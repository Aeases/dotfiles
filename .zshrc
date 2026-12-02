# Initialization code that may require console input (password prompts, [y/n]
# confirmations, etc.) must go above this block; everything else may go below.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

(( $+commands[dircolors] )) && eval "$(dircolors -b)"
HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history # Persist history
HISTSIZE=1000000
SAVEHIST=1000000
setopt autocd autopushd pushdminus pushdsilent pushdtohome
setopt SHARE_HISTORY
setopt HIST_IGNORE_SPACE # commands starting with a space stay out of history
unsetopt correct_all BEEP # no. more. AUTOCORRECT

# Plugins manager
ZINIT_HOME="${HOME}/.config/zinit/zinit.git"
[ ! -d $ZINIT_HOME ] && mkdir -p "$(dirname $ZINIT_HOME)"
[ ! -d $ZINIT_HOME/.git ] && git clone https://github.com/zdharma-continuum/zinit.git "$ZINIT_HOME"
source "${ZINIT_HOME}/zinit.zsh"

# zsh-completions is only completion files, so it goes on fpath, before compinit
zinit light zsh-users/zsh-completions

# DIV: > Compinit Setup <
autoload -Uz compinit
zstyle ':completion:*' menu select # Tab goes into the list of options.
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS} # Color-coded completions
zmodload zsh/complist

compinit
_comp_options+=(globdots) # Ensure hidden files are listed in completions

# Terminal shells only
if [[ -t 0 || -t 1 ]]; then
  setopt NO_CLOBBER APPEND_CREATE
fi

zle_highlight=('paste:none') # Disable highlighting pasted text

# DIV: >>> MY CUSTOM KEYBINDS <<<

# Makes Alt+a accept zsh autosuggestions
bindkey '^[a' autosuggest-accept 

# Edit line in vim buffer. Bound in zvm_after_init because zsh-vi-mode rebinds ^e to end-of-line when it loads.
autoload -U edit-command-line; zle -N edit-command-line
zvm_after_init() {
  bindkey '^e' edit-command-line
  bindkey -M viins '^[d' kill-word # kitty sends Alt+d for Ctrl+Delete
  bindkey -M vicmd '^[d' kill-word
}

# Use vim keybinds to select stuff in the autocomplete menu
bindkey -M menuselect 'h' vi-backward-char
bindkey -M menuselect 'k' vi-up-line-or-history
bindkey -M menuselect 'l' vi-forward-char
bindkey -M menuselect 'j' vi-down-line-or-history
bindkey -v '^?' backward-delete-char

# Opens yazi on alt+o and cds to its last directory on exit
function yazicd() {
	local tmp="$(mktemp -t "yazi-cwd.XXXXXX")" cwd
	yazi "$@" --cwd-file="$tmp"
	IFS= read -r -d '' cwd < "$tmp"
	[ -n "$cwd" ] && [ "$cwd" != "$PWD" ] && builtin cd -- "$cwd"
	rm -f -- "$tmp"
}
bindkey -s '^[o' 'yazicd\n' 

# Conditionals
(( $+commands[eza] )) && alias ls="eza --icons=auto"
(( $+commands[bat] )) && alias cat="bat -pp"
(( $+commands[mise] )) && eval "$(mise activate zsh)"

# source zprofile for non-login
[[ -o login ]] || [[ ! -r "${HOME}/.zprofile" ]] || source "${HOME}/.zprofile"

# DIV: ZINIT STUFF

# Load powerlevel10k theme
zinit ice depth"1" # git clone depth
zinit light romkatv/powerlevel10k
zinit light jeffreytse/zsh-vi-mode
zinit load zdharma-continuum/history-search-multi-word
zinit light hlissner/zsh-autopair
zinit light zsh-users/zsh-autosuggestions
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
ZSH_AUTOSUGGEST_HISTORY_IGNORE="cd *|ls *|zd *|xdg-open *|nautilus *|open *"
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg=8,underline"
zinit light zdharma-continuum/fast-syntax-highlighting


prepend_path "$HOME/bin"
prepend_path "$HOME/.local/bin"
append_path "$HOME/.toolscripts"

source "${HOME}/.scriptsyFripsy.bash"
[[ -r "${HOME}/.apikeys" ]] && source "${HOME}/.apikeys"

# OS specific scripts
if [ Linux = `uname` ]; then
  source "${HOME}/.profile-linux"
fi

if [ Darwin = `uname` ]; then
  source "${HOME}/.profile-macos"
fi



(( $+commands[zoxide] )) && eval "$(zoxide init zsh --cmd zd)"

append_path "$HOME/.spicetify"

# To customize prompt, run `p10k configure` or edit ~/.p10k.zsh.
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh

## [Completion]
## Completion scripts setup. Remove the following line to uninstall
[[ -f "$HOME/.dart-cli-completion/zsh-config.zsh" ]] && . "$HOME/.dart-cli-completion/zsh-config.zsh" || true
## [/Completion]

# pnpm
export PNPM_HOME="$HOME/.local/share/pnpm"
case ":$PATH:" in
  *":$PNPM_HOME:"*) ;;
  *) export PATH="$PNPM_HOME:$PATH" ;;
esac
# pnpm end


# BEGIN opam configuration
# This is useful if you're using opam as it adds:
#   - the correct directories to the PATH
#   - auto-completion for the opam binary
# This section can be safely removed at any time if needed.
[[ ! -r "$HOME/.opam/opam-init/init.zsh" ]] || source "$HOME/.opam/opam-init/init.zsh" > /dev/null 2> /dev/null
# END opam configuration



# Pins prompt to bottom of screen if kitty launched with env KITTY_SCRATCHPAD
if [[ -n $KITTY_SCRATCHPAD ]]; then
	autoload -Uz add-zsh-hook

	keep_prompt_at_bottom() {
		print -n '\e[999;1H'
	}

	add-zsh-hook precmd keep_prompt_at_bottom
fi
