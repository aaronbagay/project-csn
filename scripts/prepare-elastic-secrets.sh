#!/usr/bin/env bash
# Generate the Elastic VM's passwords and keys, encrypted with Ansible Vault:
#   ansible/.vault_pass                    the password that opens the vault
#   ansible/group_vars/elastic/vault.yml   the encrypted passwords and keys
# Run it once, before the playbook. Git ignores both files.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../ansible"
VAULT="group_vars/elastic/vault.yml" # Ansible loads this for the elastic group

# New passwords would no longer match the ones the VM was installed with.
if [[ -f "${VAULT}" ]]; then
  echo "Keeping the existing ansible/${VAULT}"
  exit 0
fi

random() { openssl rand -hex "$1"; }

# umask 077: only you can read the files made from here on.
umask 077
mkdir -p "$(dirname "${VAULT}")"
[[ -f .vault_pass ]] || random 32 >.vault_pass

# The text goes to ansible-vault through a pipe, so it is never on disk
# unencrypted. ansible.cfg tells ansible-vault where the vault password is.
ansible-vault encrypt --output "${VAULT}" <<EOF
vault_elastic_password: "$(random 16)"
vault_kibana_system_password: "$(random 16)"
vault_kibana_encryption_key: "$(random 32)"
vault_kibana_session_key: "$(random 32)"
EOF

echo "Ready. Next, from the ansible folder: ansible-playbook elastic.yml"
