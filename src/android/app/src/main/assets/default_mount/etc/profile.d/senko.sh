# SenkoApp shell configuration
# Loaded by /etc/profile via the profile.d mechanism (login shells only).

# Keep the terminal's display name consistent with iOS, independently of
# the Android device hostname. This profile is refreshed on every boot.
export PS1='\u@senko:\w\$ '

export HISTFILE="$HOME/.ash_history"
export HISTSIZE=1000

export ENV="$HOME/.ashrc"

export PAGER=less

export BROWSER=/usr/local/bin/senko-open

# T222: Force uv to symlink package files instead of hardlinking them.
# Originally a workaround for PRoot's link2symlink .l2s.* sentinels (EPERM on
# re-link, upstream #7).
export UV_LINK_MODE=symlink
