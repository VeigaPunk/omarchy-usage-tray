#!/usr/bin/env bash
# Parallel runner for tests/test-*.sh.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tests/run.sh [-h|--help] [TEST...]

Run every tests/test-*.sh in parallel, or only the named tests
(tests/run.sh vercel amr runs tests/test-vercel.sh and tests/test-amr.sh).
Set JOBS to cap parallelism (default: nproc).
EOF
}

# A caller's environment must not change test outcomes.
while IFS= read -r var; do
  case $var in
    AI_USAGE_* | AI_GATEWAY_API_KEY) unset "$var" ;;
  esac
done < <(compgen -e)

tests_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

files=()
if (($# == 0)); then
  shopt -s nullglob
  for file in "$tests_dir"/test-*.sh; do
    files+=("$file")
  done
  shopt -u nullglob
else
  for arg in "$@"; do
    case $arg in
      -h | --help)
        usage
        exit 0
        ;;
      -*)
        usage >&2
        exit 2
        ;;
    esac
    if [[ ! $arg =~ ^[A-Za-z0-9._-]+$ || ! -f "$tests_dir/test-$arg.sh" ]]; then
      printf 'tests/run.sh: unknown test: %s\n' "$arg" >&2
      usage >&2
      exit 2
    fi
    files+=("$tests_dir/test-$arg.sh")
  done
fi

if ((${#files[@]} == 0)); then
  echo 'tests/run.sh: no tests found' >&2
  exit 1
fi

max_jobs="${JOBS:-$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}"
if [[ ! $max_jobs =~ ^[1-9][0-9]*$ ]]; then
  echo 'tests/run.sh: JOBS must be a positive integer' >&2
  exit 2
fi

log_dir="$(mktemp -d)"
declare -A active=()
declare -A started_at=()
declare -A log_of=()
failed_names=()
failed_logs=()
any_failed=0
use_setsid=0
if command -v setsid >/dev/null 2>&1; then
  use_setsid=1
fi

cleanup() {
  local pid
  if ((${#active[@]} > 0)); then
    trap '' INT TERM
    for pid in "${!active[@]}"; do
      if ((use_setsid)); then
        kill -TERM -- "-$pid" 2>/dev/null || true
      else
        kill -TERM "$pid" 2>/dev/null || true
      fi
    done
    wait 2>/dev/null || true
  fi
  rm -rf "$log_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

now_ns() {
  date +%s%N
}

finish_one() {
  local done_pid='' rc=0 name start end log ms
  wait -n -p done_pid || rc=$?
  [[ -n $done_pid && -n ${active[$done_pid]:-} ]] || return 0
  name="${active[$done_pid]}"
  start="${started_at[$done_pid]}"
  log="${log_of[$done_pid]}"
  unset "active[$done_pid]" "started_at[$done_pid]" "log_of[$done_pid]"
  end="$(now_ns)"
  ms=$(((end - start) / 1000000))
  if ((rc == 0)); then
    printf 'PASS %s %d.%ds\n' "$name" "$((ms / 1000))" "$(((ms % 1000) / 100))"
  else
    printf 'FAIL %s (exit %d)\n' "$name" "$rc"
    any_failed=1
    failed_names+=("$name")
    failed_logs+=("$log")
  fi
}

for idx in "${!files[@]}"; do
  file="${files[$idx]}"
  base="${file##*/}"
  name="${base#test-}"
  name="${name%.sh}"
  if ((${#active[@]} >= max_jobs)); then
    finish_one
  fi
  log="$log_dir/$idx-$name.log"
  started="$(now_ns)"
  if ((use_setsid)); then
    setsid bash "$file" >"$log" 2>&1 &
  else
    bash "$file" >"$log" 2>&1 &
  fi
  pid=$!
  active["$pid"]="$name"
  started_at["$pid"]="$started"
  log_of["$pid"]="$log"
done

while ((${#active[@]} > 0)); do
  finish_one
done

if ((any_failed)); then
  for i in "${!failed_names[@]}"; do
    printf -- '--- output: %s ---\n' "${failed_names[$i]}"
    cat "${failed_logs[$i]}"
  done
  exit 1
fi
