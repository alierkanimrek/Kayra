# Start the installer once on the live image's tty1. The live-medium and
# command checks keep installed systems from running void-installer.
if [ -z "${INSTALLER_STARTED:-}" ] &&
   [ -d /run/initramfs/live ] &&
   [ -x /usr/bin/void-installer ] &&
   [ "$(tty 2>/dev/null)" = "/dev/tty1" ]; then
    export INSTALLER_STARTED=1
    clear
    sudo /usr/bin/void-installer
fi

# Login shells read ~/.bash_profile instead of ~/.bashrc.
[ -r "$HOME/.bashrc" ] && . "$HOME/.bashrc"
[ -r "$HOME/.profile" ] && . "$HOME/.profile"
