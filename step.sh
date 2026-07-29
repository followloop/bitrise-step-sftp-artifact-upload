#!/bin/bash
set -eo pipefail

# ------------------------------------------------------------------------------
# SFTP Artifact Upload
# Uploads files/directories to a remote server via SFTP.
# ------------------------------------------------------------------------------

RESTORE='\033[0m'
RED='\033[00;31m'
YELLOW='\033[00;33m'
BLUE='\033[00;34m'
GREEN='\033[00;32m'

function color_echo {
	color=$1
	msg=$2
	echo -e "${color}${msg}${RESTORE}"
}

function echo_fail {
	color_echo "${RED}" "$1"
	exit 1
}

function echo_warn {
	color_echo "${YELLOW}" "$1"
}

function echo_info {
	color_echo "${BLUE}" "$1"
}

function echo_done {
	color_echo "${GREEN}" "$1"
}

function validate_required_input {
	key=$1
	value=$2
	if [ -z "${value}" ]; then
		echo_fail "Missing required input: ${key}"
	fi
}

# ------------------------------------------------------------------------------
# Input validation

echo_info "Configs:"
echo "* hostname: ${hostname}"
echo "* port: ${port}"
echo "* username: ***"
echo "* ssh_private_key: $([ -n "${ssh_private_key}" ] && echo "***" || echo "(not provided)")"
echo "* ssh_certificate: $([ -n "${ssh_certificate}" ] && echo "***" || echo "(not provided)")"
echo "* password: $([ -n "${password}" ] && echo "***" || echo "(not provided)")"
echo "* artifact_path: ${artifact_path}"
echo "* remote_path: ${remote_path}"
echo "* verify_host_key: ${verify_host_key}"
echo "* debug_mode: ${debug_mode}"
echo

validate_required_input "hostname" "${hostname}"
validate_required_input "port" "${port}"
validate_required_input "username" "${username}"
validate_required_input "artifact_path" "${artifact_path}"
validate_required_input "remote_path" "${remote_path}"

if [ -z "${ssh_private_key}" ] && [ -z "${password}" ]; then
	echo_fail "No authentication method provided: set either ssh_private_key (recommended) or password."
fi

if [ -n "${ssh_certificate}" ] && [ -z "${ssh_private_key}" ]; then
	echo_fail "ssh_certificate requires ssh_private_key to be set as well."
fi

# ------------------------------------------------------------------------------
# Collect artifacts (newline-separated, glob patterns supported)

artifacts=()
shopt -s nullglob
# globstar (**) requires bash 4+; on older shells (macOS default bash 3.2)
# ** degrades to * matching
shopt -s globstar 2>/dev/null || true
while IFS= read -r raw_path; do
	# trim surrounding whitespace
	trimmed="$(echo "${raw_path}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
	[ -z "${trimmed}" ] && continue

	matched=false
	for expanded in ${trimmed}; do
		if [ -e "${expanded}" ]; then
			artifacts+=("${expanded}")
			matched=true
		fi
	done

	if [ "${matched}" = false ]; then
		echo_fail "Artifact path does not exist or matched no files: ${trimmed}"
	fi
done <<< "${artifact_path}"
shopt -u nullglob
shopt -u globstar 2>/dev/null || true

if [ ${#artifacts[@]} -eq 0 ]; then
	echo_fail "No artifacts found to upload."
fi

echo_info "Artifacts to upload (${#artifacts[@]}):"
for f in "${artifacts[@]}"; do
	echo "* ${f}"
done
echo

# ------------------------------------------------------------------------------
# Prepare authentication

tmp_dir="$(mktemp -d)"
key_file=""
cert_file=""

function cleanup {
	rm -rf "${tmp_dir}"
}
trap cleanup EXIT

if [ -n "${ssh_private_key}" ]; then
	if [ -f "${ssh_private_key}" ]; then
		key_file="${ssh_private_key}"
	else
		key_file="${tmp_dir}/ssh_key"
		printf '%s\n' "${ssh_private_key}" > "${key_file}"
		chmod 600 "${key_file}"
	fi

	if [ -n "${ssh_certificate}" ]; then
		if [ -f "${ssh_certificate}" ]; then
			cert_file="${ssh_certificate}"
		else
			cert_file="${tmp_dir}/ssh_key-cert.pub"
			printf '%s\n' "${ssh_certificate}" > "${cert_file}"
			chmod 644 "${cert_file}"
		fi
	fi
else
	# Password auth requires sshpass
	if ! command -v sshpass >/dev/null 2>&1; then
		echo_warn "sshpass not found, attempting to install..."
		if [ "$(uname)" = "Darwin" ]; then
			brew install esolitos/ipa/sshpass || echo_fail "Failed to install sshpass. Use SSH key authentication instead, or install sshpass in a Script step before this step."
		else
			sudo apt-get update -qq && sudo apt-get install -y -qq sshpass || echo_fail "Failed to install sshpass. Use SSH key authentication instead."
		fi
	fi
fi

# ------------------------------------------------------------------------------
# Build sftp options

sftp_opts=(-P "${port}")

if [ "${verify_host_key}" != "yes" ]; then
	sftp_opts+=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
fi

if [ "${debug_mode}" = "yes" ]; then
	sftp_opts+=(-v)
else
	sftp_opts+=(-o LogLevel=ERROR)
fi

if [ -n "${key_file}" ]; then
	sftp_opts+=(-o BatchMode=yes -o PasswordAuthentication=no -o IdentitiesOnly=yes -i "${key_file}")
	if [ -n "${cert_file}" ]; then
		sftp_opts+=(-o CertificateFile="${cert_file}")
	fi
else
	sftp_opts+=(-o PubkeyAuthentication=no -o PreferredAuthentications=password)
fi

# ------------------------------------------------------------------------------
# Check whether the remote directory already exists

function run_sftp {
	if [ -n "${key_file}" ]; then
		sftp "${sftp_opts[@]}" -b "$1" "${username}@${hostname}"
	else
		SSHPASS="${password}" sshpass -e sftp "${sftp_opts[@]}" -oBatchMode=no -b "$1" "${username}@${hostname}"
	fi
}

remote_dir_exists=false
probe_batch="${tmp_dir}/sftp_probe"
printf 'cd "%s"\nbye\n' "${remote_path}" > "${probe_batch}"
if run_sftp "${probe_batch}" >/dev/null 2>&1; then
	remote_dir_exists=true
	echo_info "Remote directory ${remote_path} already exists, skipping creation."
else
	echo_info "Remote directory ${remote_path} does not exist, it will be created."
fi

# ------------------------------------------------------------------------------
# Build sftp batch file

batch_file="${tmp_dir}/sftp_batch"

{
	if [ "${remote_dir_exists}" = false ]; then
		# Create the remote directory tree (mkdir has no -p in sftp, so create
		# each level; the leading '-' tells sftp to ignore "already exists"
		# errors on parent levels).
		IFS='/' read -ra parts <<< "${remote_path}"
		current=""
		for part in "${parts[@]}"; do
			[ -z "${part}" ] && continue
			if [ -z "${current}" ] && [ "${remote_path:0:1}" != "/" ]; then
				current="${part}"
			else
				current="${current}/${part}"
			fi
			echo "-mkdir \"${current}\""
		done
	fi

	for f in "${artifacts[@]}"; do
		if [ -d "${f}" ]; then
			echo "put -r \"${f}\" \"${remote_path}\""
		else
			echo "put \"${f}\" \"${remote_path}\""
		fi
	done

	echo "bye"
} > "${batch_file}"

if [ "${debug_mode}" = "yes" ]; then
	echo_info "SFTP batch commands:"
	cat "${batch_file}"
	echo
fi

# ------------------------------------------------------------------------------
# Upload

echo_info "Uploading to sftp://${hostname}:${port}${remote_path} ..."

run_sftp "${batch_file}"

# ------------------------------------------------------------------------------
# Export output

if command -v envman >/dev/null 2>&1; then
	envman add --key SFTP_UPLOAD_REMOTE_PATH --value "${remote_path}"
fi

echo
echo_done "Successfully uploaded ${#artifacts[@]} artifact(s) to ${remote_path}"
