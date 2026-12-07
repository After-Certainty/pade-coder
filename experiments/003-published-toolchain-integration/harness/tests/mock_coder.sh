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

# Stable fake IDs derived from names.
fake_id() {
  python3 -c 'import hashlib,sys; print(hashlib.sha1(sys.argv[1].encode()).hexdigest()[:8]+"-"+hashlib.sha1(sys.argv[1].encode()).hexdigest()[8:12]+"-4000-8000-"+hashlib.sha1(sys.argv[1].encode()).hexdigest()[12:24])' "$1"
}

OWNER_ID="616087bc-5f60-4f63-8407-322e5b1ba2e8"
OWNER_NAME="test-user"

json_mode=0
args=()
for a in "$@"; do
  if [[ "$a" == "-o" || "$a" == "--output" ]]; then
    json_mode=pending
    continue
  fi
  if [[ "$json_mode" == "pending" ]]; then
    [[ "$a" == "json" ]] && json_mode=1 || json_mode=0
    continue
  fi
  args+=("$a")
done
set -- "${args[@]}"

cmd="${1:-}"
shift || true

case "$cmd" in
  whoami)
    if [[ -f "$STATE/fail_whoami" ]]; then
      echo "not authenticated" >&2
      exit 1
    fi
    if [[ "$json_mode" -eq 1 ]]; then
      cat <<EOF
[{"url":"http://127.0.0.1:3000","username":"$OWNER_NAME","user_id":"$OWNER_ID","organization_ids":["org-1"]}]
EOF
    else
      echo "coder whoami: authenticated as $OWNER_NAME"
    fi
    ;;
  list)
    if [[ -f "$STATE/fail_list" ]]; then
      echo "mock: list failed" >&2
      exit 1
    fi
    if [[ "$json_mode" -eq 1 ]]; then
      if [[ -f "$STATE/fail_list_json" ]]; then
        echo "mock: list -o json failed" >&2
        exit 1
      fi
      python3 - "$STATE" "$OWNER_ID" "$OWNER_NAME" <<'PY'
import json,sys,hashlib,os
state, owner_id, owner_name = sys.argv[1:4]
def fid(n):
  h=hashlib.sha1(n.encode()).hexdigest()
  return f"{h[:8]}-{h[8:12]}-4000-8000-{h[12:24]}"
out=[{
  "id": fid("gcp-dev"),
  "name": "gcp-dev",
  "owner_id": owner_id,
  "owner_name": owner_name,
  "template_id": fid("gcp-development"),
  "template_name": "gcp-development",
}]
ws_dir=os.path.join(state,"workspaces")
for name in sorted(os.listdir(ws_dir)):
  path=os.path.join(ws_dir,name)
  if not os.path.isfile(path) or name.endswith(".template"):
    continue
  tpl_name="mock"
  tpl_path=os.path.join(ws_dir, name+".template")
  if os.path.isfile(tpl_path):
    tpl_name=open(tpl_path,encoding="utf-8").read().strip() or "mock"
  out.append({
    "id": fid(name),
    "name": name,
    "owner_id": owner_id,
    "owner_name": owner_name,
    "template_id": fid(tpl_name),
    "template_name": tpl_name,
  })
print(json.dumps(out))
PY
    else
      echo "WORKSPACE  STATUS"
      echo "test-user/gcp-dev  running"
      for f in "$STATE/workspaces"/*; do
        [[ -f "$f" ]] || continue
        base="$(basename "$f")"
        echo "test-user/${base}  running"
      done
    fi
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
        if [[ "$json_mode" -eq 1 ]]; then
          if [[ -f "$STATE/fail_templates_list_json" ]]; then
            echo "mock: templates list -o json failed" >&2
            exit 1
          fi
          python3 - "$STATE" "$OWNER_ID" "$OWNER_NAME" <<'PY'
import json,sys,hashlib,os
state, owner_id, owner_name = sys.argv[1:4]
def fid(n):
  h=hashlib.sha1(n.encode()).hexdigest()
  return f"{h[:8]}-{h[8:12]}-4000-8000-{h[12:24]}"
out=[{"Template":{
  "id": fid("gcp-development"),
  "name": "gcp-development",
  "created_by_id": owner_id,
  "created_by_name": owner_name,
}}]
td=os.path.join(state,"templates")
for name in sorted(os.listdir(td)):
  path=os.path.join(td,name)
  if os.path.isfile(path):
    out.append({"Template":{
      "id": fid(name),
      "name": name,
      "created_by_id": owner_id,
      "created_by_name": owner_name,
    }})
print(json.dumps(out))
PY
        else
          echo "NAME"
          echo "gcp-development"
          for f in "$STATE/templates"/*; do
            [[ -f "$f" ]] || continue
            basename "$f"
          done
        fi
        ;;
      create)
        name="${1:-}"
        if [[ -f "$STATE/fail_templates_create" ]]; then
          echo "mock: templates create failed" >&2
          exit 1
        fi
        [[ -n "$name" ]] || { echo "templates create: name required" >&2; exit 1; }
        mkdir -p "$STATE/templates"
        # Race injection: appear after caller's precheck, before create resolves.
        if [[ -f "$STATE/collide_before_create" ]]; then
          : >"$STATE/templates/$name"
        fi
        if [[ -f "$STATE/templates/$name" ]]; then
          echo "mock: template \"$name\" already exists" >&2
          exit 1
        fi
        : >"$STATE/templates/$name"
        echo "created template $name"
        ;;
      push)
        name="${1:-}"
        if [[ -f "$STATE/fail_push" ]]; then
          echo "mock: templates push failed" >&2
          exit 1
        fi
        [[ -n "$name" ]] || { echo "templates push: name required" >&2; exit 1; }
        mkdir -p "$STATE/templates"
        # Push upserts — but harness must only call it after create-owned ID.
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
    shift || true
    tpl_for_ws=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --template) tpl_for_ws="${2:-}"; shift 2 || true ;;
        --template=*) tpl_for_ws="${1#--template=}"; shift ;;
        *) shift ;;
      esac
    done
    if [[ -f "$STATE/fail_create" ]]; then
      echo "mock: create failed" >&2
      exit 1
    fi
    : >"$STATE/workspaces/$name"
    if [[ -n "$tpl_for_ws" ]]; then
      printf '%s\n' "$tpl_for_ws" >"$STATE/workspaces/${name}.template"
    fi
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
    echo "mock_coder: ssh not implemented in this mock" >&2
    exit 1
    ;;
  *)
    echo "mock_coder: unknown command: $cmd" >&2
    exit 1
    ;;
esac
