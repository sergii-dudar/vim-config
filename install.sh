#!/usr/bin/env bash
# Link this config as ~/.config/vim, the place Vim reads it from, unless it is linked there already.
#
#   ./install.sh
#
# The config is the directory this script is in, wherever the repository was cloned to and wherever the script
# is called from: no path is written down here. A link that leads somewhere else is put right (a link only
# points, nothing is lost with it); a real file or directory at that place is left alone, with a message.
set -euo pipefail

config_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
config_home=${XDG_CONFIG_HOME:-$HOME/.config}
link=$config_home/vim

# The directory the link leads to now, by its real path; nothing when there is no link or it leads nowhere.
linked_to() {
    if [ -L "$link" ]; then
        (cd -P "$link" 2>/dev/null && pwd -P) || true
    fi
}

if [ "$(linked_to)" = "$config_dir" ]; then
    echo "already linked: $link -> $config_dir"
elif [ -e "$link" ] && [ ! -L "$link" ]; then
    echo "$link exists and is not a link: move it away first" >&2
    exit 1
else
    if [ -L "$link" ]; then
        echo "replacing the link that led to $(readlink "$link")"
        rm "$link"
    fi
    mkdir -p "$config_home"
    ln -s "$config_dir" "$link"
    echo "linked: $link -> $config_dir"
fi

# Vim looks at these first, and with one of them it never reads ~/.config/vim
for other in "$HOME/.vimrc" "$HOME/.vim/vimrc"; do
    if [ -e "$other" ]; then
        echo "warning: $other exists, Vim reads it instead of $link" >&2
    fi
done