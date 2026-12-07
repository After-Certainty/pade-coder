#!/usr/bin/env bash
# Fake Coder CLI for Exp003 harness unit tests (no network, no credentials).
#
# State directory: MOCK_CODER_STATE (required).
# Optional failure injection via files under that state dir:
#   fail_list, fail_templates_list, fail_delete, fail_templates_delete,
#   fail_whoami, fail_create, fail_push
set -euo pipefail

STATE="${MOCK_CODER_STATE:?MOCK_CODER_STATE required}"
mkdir -p "$STATE/templates" "$STATE/workspaces"

cmd="${1:-}"
shift || true

case "$cmd" in
  whoami)
    if [[ -f "$STATE/fail_whoami" ]]; then
      echo "not authenticated" >&2
      exit 1
    fi
    echo "coder whoami: authenticated as test-user"
    ;;
  list)
    if [[ -f "$STATE/fail_list" ]]; then
      echo "mock: list failed" >&2
      exit 1
    fi
    echo "WORKSPACE  STATUS"
    # Always show protected workspace.
    echo "test-user/gcp-dev  running"
    for f in "$STATE/workspaces"/*; do
      [[ -f "$f" ]] || continue
      base="$(basename "$f")"
      echo "test-user/${base}  running"
    done
    ;;
  templates)
    sub="${1:-}"
    shift || true
    case "$sub" in
      list)
        if [[ -f "$STATE/fail_templates_list" ]]; then
          echo "mock: templates list failed" >&2
          exit 1
        fi
        echo "NAME"
        echo "gcp-development"
        for f in "$STATE/templates"/*; do
          [[ -f "$f" ]] || continue
          basename "$f"
        done
        ;;
      push)
        name="${1:-}"
        if [[ -f "$STATE/fail_push" ]]; then
          echo "mock: templates push failed" >&2
          exit 1
        fi
        [[ -n "$name" ]] || { echo "templates push: name required" >&2; exit 1; }
        mkdir -p "$STATE/templates"
        : >"$STATE/templates/$name"
        echo "pushed template $name"
        ;;
      delete)
        name="${1:-}"
        if [[ -f "$STATE/fail_templates_delete" ]]; then
          echo "mock: templates delete failed" >&2
          exit 1
        fi
        rm -f "$STATE/templates/$name"
        echo "deleted template $name"
        ;;
      edit)
        echo "edited template ${1:-}"
        ;;
      *)
        echo "mock_coder: unknown templates subcommand: $sub" >&2
        exit 1
        ;;
    esac
    ;;
  create)
    name="${1:-}"
    if [[ -f "$STATE/fail_create" ]]; then
      echo "mock: create failed" >&2
      exit 1
    fi
    : >"$STATE/workspaces/$name"
    echo "created workspace $name"
    ;;
  delete)
    name="${1:-}"
    base="${name##*/}"
    if [[ -f "$STATE/fail_delete" ]]; then
      echo "mock: delete failed" >&2
      exit 1
    fi
    rm -f "$STATE/workspaces/$base"
    echo "deleted workspace $name"
    ;;
  update)
    echo "updated workspace ${1:-}"
    ;;
  ssh)
    # Minimal stub — unit tests should not need real SSH.
    echo "mock_coder: ssh not implemented in this mock" >&2
    exit 1
    ;;
  *)
    echo "mock_coder: unknown command: $cmd" >&2
    exit 1
    ;;
esac
