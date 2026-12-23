#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
SCRIPT_PATH="${REPO_ROOT}/ob-build-docker"

# shellcheck source=../ob-build-docker
source "${SCRIPT_PATH}"

PASS_COUNT=0
FAIL_COUNT=0

# Recording Docker fake adapter state (reset before each test)
FAKE_DOCKER_LOG=""
FAKE_CONTEXT_ENDPOINT="unix:///var/run/docker.sock"
FAKE_IMAGE_EXISTS="yes"
FAKE_IMAGE_ENV=$'HOME=/home/builder\nUSERNAME=builder'
FAKE_CONTAINER_RUNNING="true"
FAKE_CONTAINER_ENV=$'HOME=/home/builder\nUSERNAME=builder'

fake_docker_adapter() {
   printf '%s\n' "$*" >>"${FAKE_DOCKER_LOG}"

   case "$1" in
      context)
         printf '%s\n' "${FAKE_CONTEXT_ENDPOINT}"
         return 0
         ;;
      image)
         if [[ "${FAKE_IMAGE_EXISTS}" != yes ]]; then
            return 1
         fi
         printf '%s\n' "${FAKE_IMAGE_ENV}"
         return 0
         ;;
      inspect)
         printf '%s\n' "${FAKE_CONTAINER_RUNNING}"
         return 0
         ;;
      container)
         printf '%s\n' "${FAKE_CONTAINER_ENV}"
         return 0
         ;;
      run|exec|build)
         return 0
         ;;
      *)
         echo "unexpected docker command: $*" >&2
         return 1
         ;;
   esac
}

assert_contains() {
   local haystack=$1
   local needle=$2
   local label=$3

   if [[ "${haystack}" != *"${needle}"* ]]; then
      echo "  ASSERTION FAILED (${label}): expected to contain: ${needle}" >&2
      echo "  ACTUAL: ${haystack}" >&2
      return 1
   fi
}

assert_not_contains() {
   local haystack=$1
   local needle=$2
   local label=$3

   if [[ "${haystack}" == *"${needle}"* ]]; then
      echo "  ASSERTION FAILED (${label}): expected NOT to contain: ${needle}" >&2
      echo "  ACTUAL: ${haystack}" >&2
      return 1
   fi
}

assert_eq() {
   local expected=$1
   local actual=$2
   local label=$3

   if [[ "${expected}" != "${actual}" ]]; then
      echo "  ASSERTION FAILED (${label}): expected '${expected}', got '${actual}'" >&2
      return 1
   fi
}

write_config() {
   local config_path=$1
   local mount_creds=${2:-no}

   cat >"${config_path}" <<EOF
SOURCE_DIR="../source"
DOWNLOADS_DIR="../downloads"
SSTATE_DIR="../sstate-cache"
MOUNT_GIT_CREDENTIALS="${mount_creds}"
EOF
}

run_test() {
   local test_name=$1
   local tmp_dir

   tmp_dir=$(mktemp -d)
   FAKE_DOCKER_LOG="${tmp_dir}/docker.log"
   : >"${FAKE_DOCKER_LOG}"
   FAKE_CONTEXT_ENDPOINT="unix:///var/run/docker.sock"
   FAKE_IMAGE_EXISTS="yes"
   FAKE_IMAGE_ENV=$'HOME=/home/builder\nUSERNAME=builder'
   FAKE_CONTAINER_RUNNING="true"
   FAKE_CONTAINER_ENV=$'HOME=/home/builder\nUSERNAME=builder'
   DOCKER_ADAPTER="fake_docker_adapter"
   unset DOCKER_HOST || true

   if "${test_name}" "${tmp_dir}"; then
      echo "PASS: ${test_name}"
      PASS_COUNT=$((PASS_COUNT + 1))
   else
      echo "FAIL: ${test_name}" >&2
      FAIL_COUNT=$((FAIL_COUNT + 1))
   fi

   rm -rf "${tmp_dir}"
}

test_start_container_mounts_workspace_and_git_files() {
   local tmp_dir=$1
   local root_dir="${tmp_dir}/tool"
   local host_home="${tmp_dir}/home"
   local config_path="${root_dir}/config.conf"
   local log_content
   local inspect_count
   local resolved_source
   local resolved_downloads
   local resolved_sstate
   local resolved_gitconfig
   local resolved_creds

   mkdir -p "${root_dir}" "${tmp_dir}/source" "${host_home}"
   touch "${host_home}/.gitconfig" "${host_home}/.git-credentials"
   write_config "${config_path}" "yes"

   start_container "${config_path}" "${root_dir}" "${host_home}"

   [[ -d "${tmp_dir}/downloads" ]] || { echo "downloads dir not created" >&2; return 1; }
   [[ -d "${tmp_dir}/sstate-cache" ]] || { echo "sstate-cache dir not created" >&2; return 1; }

   log_content=$(cat "${FAKE_DOCKER_LOG}")
   inspect_count=$(grep -c '^image inspect ' "${FAKE_DOCKER_LOG}")
   assert_eq "1" "${inspect_count}" "single docker image inspect call"

   resolved_source=$(realpath -- "${tmp_dir}/source")
   resolved_downloads=$(realpath -- "${tmp_dir}/downloads")
   resolved_sstate=$(realpath -- "${tmp_dir}/sstate-cache")
   resolved_gitconfig=$(realpath -- "${host_home}/.gitconfig")
   resolved_creds=$(realpath -- "${host_home}/.git-credentials")

   assert_contains "${log_content}" "--volume ${resolved_source}:/home/builder/obmc:rw" "source mount"
   assert_contains "${log_content}" "--volume ${resolved_downloads}:/home/builder/downloads:rw" "downloads mount"
   assert_contains "${log_content}" "--volume ${resolved_sstate}:/home/builder/sstate-cache:rw" "sstate mount"
   assert_contains "${log_content}" "--volume ${resolved_gitconfig}:/home/builder/.gitconfig:ro" "gitconfig mount"
   assert_contains "${log_content}" "--volume ${resolved_creds}:/home/builder/.git-credentials:ro" "git-credentials mount"
   assert_contains "${log_content}" "--workdir /home/builder/obmc" "workdir"
   assert_contains "${log_content}" "--name ${CONTAINER_NAME} --hostname ${CONTAINER_NAME}" "container identity"
   assert_contains "${log_content}" " ${IMAGE_NAME}" "image name"
}

test_start_container_skips_git_credentials_when_disabled() {
   local tmp_dir=$1
   local root_dir="${tmp_dir}/tool"
   local host_home="${tmp_dir}/home"
   local config_path="${root_dir}/config.conf"
   local log_content

   mkdir -p "${root_dir}" "${tmp_dir}/source" "${host_home}"
   touch "${host_home}/.gitconfig" "${host_home}/.git-credentials"
   write_config "${config_path}" "no"

   start_container "${config_path}" "${root_dir}" "${host_home}"

   log_content=$(cat "${FAKE_DOCKER_LOG}")
   assert_contains "${log_content}" ":/home/builder/.gitconfig:ro" "gitconfig mounted"
   assert_not_contains "${log_content}" ".git-credentials" "git-credentials omitted"
}

test_start_container_rejects_remote_docker_host() {
   local tmp_dir=$1
   local root_dir="${tmp_dir}/tool"
   local host_home="${tmp_dir}/home"
   local config_path="${root_dir}/config.conf"
   local err_output=""
   local status=0

   mkdir -p "${root_dir}" "${tmp_dir}/source" "${host_home}"
   write_config "${config_path}" "no"

   DOCKER_HOST="tcp://127.0.0.1:2375"
   err_output=$(start_container "${config_path}" "${root_dir}" "${host_home}" 2>&1) || status=$?
   unset DOCKER_HOST

   assert_eq "1" "${status}" "non-zero status for remote docker"
   assert_contains "${err_output}" "a local Docker daemon using a Unix socket is required." "error message"
   assert_eq "" "$(cat "${FAKE_DOCKER_LOG}")" "no docker run invoked"
}

test_start_container_fails_when_source_dir_missing() {
   local tmp_dir=$1
   local root_dir="${tmp_dir}/tool"
   local host_home="${tmp_dir}/home"
   local config_path="${root_dir}/config.conf"
   local err_output=""
   local status=0

   mkdir -p "${root_dir}" "${host_home}"
   write_config "${config_path}" "no"

   err_output=$(start_container "${config_path}" "${root_dir}" "${host_home}" 2>&1) || status=$?

   assert_eq "1" "${status}" "non-zero status for missing source dir"
   assert_contains "${err_output}" "source directory does not exist:" "error message"
}

test_start_container_fails_when_image_missing() {
   local tmp_dir=$1
   local root_dir="${tmp_dir}/tool"
   local host_home="${tmp_dir}/home"
   local config_path="${root_dir}/config.conf"
   local err_output=""
   local status=0

   mkdir -p "${root_dir}" "${tmp_dir}/source" "${host_home}"
   write_config "${config_path}" "no"
   FAKE_IMAGE_EXISTS="no"

   err_output=$(start_container "${config_path}" "${root_dir}" "${host_home}" 2>&1) || status=$?

   assert_eq "1" "${status}" "non-zero status for missing image"
   assert_contains "${err_output}" "image '${IMAGE_NAME}' does not exist." "error message"
}

test_open_shell_attaches_to_running_container() {
   local log_content

   open_shell

   log_content=$(cat "${FAKE_DOCKER_LOG}")
   assert_contains "${log_content}" "exec --user builder:builder --workdir /home/builder/obmc --interactive --tty ${CONTAINER_NAME} /bin/bash -i" "docker exec args"
}

test_open_shell_fails_when_container_not_running() {
   local err_output=""
   local status=0

   FAKE_CONTAINER_RUNNING="false"
   err_output=$(open_shell 2>&1) || status=$?

   assert_eq "1" "${status}" "non-zero status when container stopped"
   assert_contains "${err_output}" "container '${CONTAINER_NAME}' is not running." "error message"
}

test_build_image_uses_docker_seam() {
   local tmp_dir=$1
   local log_content

   build_image "${tmp_dir}"

   log_content=$(cat "${FAKE_DOCKER_LOG}")
   assert_contains "${log_content}" "build --pull --build-arg userid=$(id -u) --build-arg groupid=$(id -g) --file ${tmp_dir}/Containerfile --tag ${IMAGE_NAME} ${tmp_dir}" "docker build args"
}

test_load_workspace_config_resolves_relative_and_absolute_paths() {
   local tmp_dir=$1
   local config_path="${tmp_dir}/config.conf"
   local -A cfg=()

   cat >"${config_path}" <<'EOF'
  # Leading spaces and comments are ignored
  SOURCE_DIR="../source"
  DOWNLOADS_DIR="/abs/downloads"
  SSTATE_DIR="../sstate-cache"
  MOUNT_GIT_CREDENTIALS="yes"
EOF

   load_workspace_config cfg "${config_path}" "/workspace/tool"

   assert_eq "/workspace/tool/../source" "${cfg[source_dir]}" "relative source_dir"
   assert_eq "/abs/downloads" "${cfg[downloads_dir]}" "absolute downloads_dir"
   assert_eq "/workspace/tool/../sstate-cache" "${cfg[sstate_dir]}" "relative sstate_dir"
   assert_eq "yes" "${cfg[mount_git_credentials]}" "mount_git_credentials"
   assert_eq "" "${SOURCE_DIR:-}" "no SOURCE_DIR global leaked"
   assert_eq "" "${TRIMMED_VALUE:-}" "no TRIMMED_VALUE global leaked"
}

assert_config_rejected() {
   local config_path=$1
   local root_dir=$2
   local expected_err=$3
   local label=$4
   local -A cfg=()
   local err_output=""
   local status=0

   err_output=$(load_workspace_config cfg "${config_path}" "${root_dir}" 2>&1) || status=$?
   assert_eq "1" "${status}" "${label} status"
   assert_contains "${err_output}" "${expected_err}" "${label} error"
}

test_load_workspace_config_rejects_invalid_configs() {
   local tmp_dir=$1
   local config_path="${tmp_dir}/bad.conf"

   # Missing file
   assert_config_rejected "${tmp_dir}/missing.conf" "${tmp_dir}" "path configuration does not exist:" "missing file"

   # Missing required key
   cat >"${config_path}" <<'EOF'
SOURCE_DIR="../source"
DOWNLOADS_DIR="../downloads"
MOUNT_GIT_CREDENTIALS="no"
EOF
   assert_config_rejected "${config_path}" "${tmp_dir}" "missing path configuration key: SSTATE_DIR" "missing key"

   # Duplicate key
   cat >"${config_path}" <<'EOF'
SOURCE_DIR="../source"
SOURCE_DIR="../source2"
DOWNLOADS_DIR="../downloads"
SSTATE_DIR="../sstate-cache"
MOUNT_GIT_CREDENTIALS="no"
EOF
   assert_config_rejected "${config_path}" "${tmp_dir}" "duplicate path configuration key: SOURCE_DIR" "duplicate key"

   # Unknown key
   cat >"${config_path}" <<'EOF'
SOURCE_DIR="../source"
DOWNLOADS_DIR="../downloads"
SSTATE_DIR="../sstate-cache"
MOUNT_GIT_CREDENTIALS="no"
EXTRA_KEY="value"
EOF
   assert_config_rejected "${config_path}" "${tmp_dir}" "unknown path configuration key at line 5: EXTRA_KEY" "unknown key"

   # Colon in path
   cat >"${config_path}" <<'EOF'
SOURCE_DIR="../bad:source"
DOWNLOADS_DIR="../downloads"
SSTATE_DIR="../sstate-cache"
MOUNT_GIT_CREDENTIALS="no"
EOF
   assert_config_rejected "${config_path}" "${tmp_dir}" "configured paths must not contain a colon (:)." "colon path"

   # Invalid boolean
   cat >"${config_path}" <<'EOF'
SOURCE_DIR="../source"
DOWNLOADS_DIR="../downloads"
SSTATE_DIR="../sstate-cache"
MOUNT_GIT_CREDENTIALS="true"
EOF
   assert_config_rejected "${config_path}" "${tmp_dir}" 'MOUNT_GIT_CREDENTIALS must be "yes" or "no".' "invalid bool"
}

test_cli_direct_execution_help_and_unknown_command() {
   local help_out
   local unknown_status=0

   help_out=$(bash "${SCRIPT_PATH}" help)
   assert_contains "${help_out}" "Usage: ob-build-docker <command>" "help output"

   bash "${SCRIPT_PATH}" unknown >/dev/null 2>&1 || unknown_status=$?
   assert_eq "2" "${unknown_status}" "unknown command exit code"
}

run_test test_load_workspace_config_resolves_relative_and_absolute_paths
run_test test_load_workspace_config_rejects_invalid_configs
run_test test_start_container_mounts_workspace_and_git_files
run_test test_start_container_skips_git_credentials_when_disabled
run_test test_start_container_rejects_remote_docker_host
run_test test_start_container_fails_when_source_dir_missing
run_test test_start_container_fails_when_image_missing
run_test test_open_shell_attaches_to_running_container
run_test test_open_shell_fails_when_container_not_running
run_test test_build_image_uses_docker_seam
run_test test_cli_direct_execution_help_and_unknown_command

echo "Summary: ${PASS_COUNT} passed, ${FAIL_COUNT} failed"
[[ "${FAIL_COUNT}" -eq 0 ]]
