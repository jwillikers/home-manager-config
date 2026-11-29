#!/usr/bin/env bash

# Seed the GPG agent's passphrase cache from kwallet so the key works right after login.
#
# KWallet no longer ships a pinentry, so nothing unlocks the GPG key until the first
# signature or decryption pops a prompt. pam_kwallet_init has already unlocked kwallet with
# the login password by the time this runs, so read the passphrase back out of the wallet
# and preset it against every secret key's keygrip.

wallet="${GPG_UNLOCK_WALLET:-kdewallet}"
folder="${GPG_UNLOCK_FOLDER:-Passwords}"
entry="${GPG_UNLOCK_ENTRY:-gpg}"

# gpg-preset-passphrase lives in libexec rather than bin, so it is never on PATH.
gpg_preset_passphrase="$(gpgconf --list-dirs libexecdir)/gpg-preset-passphrase"

# kwallet-query still exits 0 and prints nothing when the folder or the entry is missing,
# so an empty read has to be treated the same as a failed one.
if ! passphrase="$(kwallet-query --read-password "$entry" --folder "$folder" "$wallet" 2>/dev/null)" ||
  [ -z "$passphrase" ]; then
  echo "WARNING: No '$entry' password in the '$folder' folder of the '$wallet' wallet." >&2
  echo "WARNING: The GPG key stays locked until its passphrase is stored there." >&2
  # Spell out the system kwallet-query: the Nix build's --write-password exits 0 without
  # storing anything, so following this hint with the one on PATH silently does nothing.
  echo "WARNING: Store it with: /usr/bin/kwallet-query --write-password $entry --folder $folder $wallet" >&2
  exit 0
fi

# Preset every secret key, since the primary key signs commits
# while the encryption subkey has its own keygrip for decryption.
keygrips="$(gpg --list-secret-keys --with-colons --with-keygrip | awk -F: '/^grp:/ { print $10 }')"

if [ -z "$keygrips" ]; then
  echo "WARNING: No secret keys to unlock." >&2
  exit 0
fi

status=0
for keygrip in $keygrips; do
  if printf '%s\n' "$passphrase" | "$gpg_preset_passphrase" --preset "$keygrip"; then
    echo "INFO: Unlocked the GPG key with keygrip $keygrip."
  else
    echo "WARNING: Unable to unlock the GPG key with keygrip $keygrip." >&2
    echo "WARNING: Is allow-preset-passphrase set in gpg-agent.conf and the passphrase correct?" >&2
    status=1
  fi
done

exit "$status"
