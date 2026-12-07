import { readFile } from "node:fs/promises";
import {
  afterEach,
  beforeAll,
  describe,
  expect,
  it,
  setDefaultTimeout,
} from "bun:test";
import {
  execContainer,
  findResourceInstance,
  readFileContainer,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
} from "~test";

setDefaultTimeout(120_000);

const IMAGE = "debian:bookworm-slim";
const STUB_PATH =
  "/stubs:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
const RELEASE_URL =
  "https://github.com/After-Certainty/rc-pade/releases/download/v0.1.0";
const MODULE_DIR = "/root/.coder-modules/after-certainty/rc-pade";
const SYNC_NAME = "after-certainty-rc-pade-install";
const RC_PADE_BIN = "/root/.local/bin/rc-pade";

const requiredVars = {
  agent_id: "foo",
};

const CODER_STUB = `#!/bin/sh
[ "$1 $2" = "exp sync" ] || exit 1
case "$3" in start|complete) ;; *) exit 1 ;; esac
[ "$4" = "${SYNC_NAME}" ] || exit 1
echo "$@" >> /tmp/coder.log
`;

const renderedInstaller = (script: string) => {
  const encoded = script.match(
    /echo -n '([^']+)' \| base64 -d > .*\/scripts\/install\.sh/,
  );
  expect(encoded).not.toBeNull();
  return Buffer.from(encoded![1], "base64").toString();
};

const CURL_STUB = `#!/bin/sh
out=""
url=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    --retry|--connect-timeout|--max-time) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
echo "$url" >> /tmp/curl.log
src="/fixtures/$(basename "$url")"
[ -f "$src" ] || { echo "curl: (22) not found: $url" >&2; exit 22; }
cp "$src" "$out"
`;

const UNAME_STUB = `#!/bin/sh
case "$1" in
  -s) echo "\${FAKE_UNAME_S:-Linux}" ;;
  -m) echo "\${FAKE_UNAME_M:-x86_64}" ;;
  *) exec /usr/bin/uname "$@" ;;
esac
`;

const FIXTURES = `mkdir -p /fixtures
for version in v0.1.0 v0.0.9; do
  for arch in amd64 arm64; do
    dir="/build/$version/$arch"
    mkdir -p "$dir"
    cat > "$dir/rc-pade" <<'EOF'
#!/bin/sh
echo "$@" >> /tmp/rc-pade.log
if [ "$1" = "bind" ] && [ "$2" = "--help" ]; then
  echo "Usage: rc-pade bind [flags]"
  exit 0
fi
echo "rc-pade __TEST_RC_PADE_VERSION__"
EOF
    sed -i "s/__TEST_RC_PADE_VERSION__/$version/g" "$dir/rc-pade"
    chmod 0755 "$dir/rc-pade"
    tar -czf "/fixtures/rc-pade-"$version"-linux-"$arch".tar.gz" -C "$dir" .
  done
done
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS
`;

let cleanupFunctions: (() => Promise<void>)[] = [];
afterEach(async () => {
  const cleanups = cleanupFunctions.reverse();
  cleanupFunctions = [];
  for (const cleanup of cleanups) {
    await cleanup();
  }
});

const setup = async (vars: Record<string, string> = {}) => {
  const state = await runTerraformApply(import.meta.dir, {
    ...requiredVars,
    ...vars,
  });
  const instance = findResourceInstance(state, "coder_script", "install");
  const id = await runContainer(IMAGE);
  cleanupFunctions.push(() => removeContainer(id));

  const writeFile = (path: string, content: string, mode: string) =>
    `echo '${Buffer.from(content).toString("base64")}' | base64 -d > ${path} && chmod ${mode} ${path}`;
  const bootstrap = await execContainer(id, [
    "sh",
    "-c",
    [
      "set -eu",
      "mkdir -p /stubs",
      writeFile("/stubs/curl", CURL_STUB, "0755"),
      writeFile("/stubs/uname", UNAME_STUB, "0755"),
      writeFile("/stubs/coder", CODER_STUB, "0755"),
      writeFile("/tmp/run.sh", instance.script, "0755"),
      FIXTURES,
    ].join("\n"),
  ]);
  expect(bootstrap.stderr).toBe("");
  expect(bootstrap.exitCode).toBe(0);

  const run = (env: Record<string, string> = {}) =>
    execContainer(
      id,
      ["bash", "/tmp/run.sh"],
      [
        "-e",
        `PATH=${STUB_PATH}`,
        ...Object.entries(env).flatMap(([k, v]) => ["-e", `${k}=${v}`]),
      ],
    );
  const sh = (command: string) => execContainer(id, ["sh", "-c", command]);

  return { state, instance, id, run, sh };
};

describe("rc-pade", () => {
  beforeAll(async () => {
    await runTerraformInit(import.meta.dir);
  });

  testRequiredVariables(import.meta.dir, requiredVars);

  it("uses a non-blocking coder_script with fail-closed sync", async () => {
    const { state, instance, id, run, sh } = await setup();
    expect(
      state.resources
        .filter((resource) => resource.type === "coder_script")
        .map((resource) => [resource.module, resource.name]),
    ).toEqual([[undefined, "install"]]);
    expect(instance.agent_id).toBe(requiredVars.agent_id);
    expect(state.outputs.scripts.value).toEqual([SYNC_NAME]);
    expect(state.outputs.executable_path.value).toBe("~/.local/bin/rc-pade");
    expect(state.outputs.rc_pade_command.value).toBe("~/.local/bin/rc-pade");
    expect(state.outputs.rc_pade_version.value).toBe("v0.1.0");

    const attributes = state.resources.find(
      (resource) => resource.type === "coder_script",
    )!.instances[0].attributes;
    expect(attributes.display_name).toBe("rc-pade Install");
    expect(attributes.run_on_start).toBe(true);
    expect(attributes.start_blocks_login).toBe(false);

    const template = await readFile(
      `${import.meta.dir}/scripts/install.sh.tftpl`,
      "utf8",
    );
    expect(renderedInstaller(instance.script)).toBe(
      template.replace("${RC_PADE_VERSION}", "v0.1.0"),
    );

    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(
      await readFileContainer(id, `${MODULE_DIR}/scripts/install.sh`),
    ).toBe(renderedInstaller(instance.script));
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("installs the amd64 release and validates the executable", async () => {
    const { run, sh } = await setup();
    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("installing rc-pade v0.1.0");
    expect(result.stdout).toContain("rc-pade v0.1.0");
    expect(result.stdout).toContain("rc_pade_help_bind=");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-pade-v0.1.0-linux-amd64.tar.gz`,
    ]);

    const mode = await sh(`stat -c %a "$(readlink -f ${RC_PADE_BIN})"`);
    expect(mode.stdout.trim()).toBe("755");
    expect(
      (await sh("cat /tmp/rc-pade.log")).stdout.trim().split("\n"),
    ).toEqual(["--version", "bind --help"]);
  });

  it("selects the arm64 release on aarch64", async () => {
    const { run, sh } = await setup();
    const result = await run({ FAKE_UNAME_M: "aarch64" });
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("(linux/arm64)");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-pade-v0.1.0-linux-arm64.tar.gz`,
    ]);
  });

  it("skips re-download on restart when the artifact digest matches", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh("rm -f /tmp/curl.log /tmp/rc-pade.log");
    const second = await run();
    expect(second.exitCode).toBe(0);
    expect(second.stdout).toContain("already installed");
    expect((await sh("cat /tmp/curl.log")).stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
    ]);
    expect(
      (await sh("cat /tmp/rc-pade.log")).stdout.trim().split("\n"),
    ).toEqual(["--version", "bind --help"]);
  });

  it("supports an explicitly pinned older release", async () => {
    const { run, sh } = await setup({ rc_pade_version: "0.0.9" });
    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("rc-pade v0.0.9");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      "https://github.com/After-Certainty/rc-pade/releases/download/v0.0.9/SHA256SUMS",
      "https://github.com/After-Certainty/rc-pade/releases/download/v0.0.9/rc-pade-v0.0.9-linux-amd64.tar.gz",
    ]);
  });

  it("rejects unsupported architectures before downloading", async () => {
    const { run, sh } = await setup();
    const result = await run({ FAKE_UNAME_M: "riscv64" });
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain(
      "unsupported workspace architecture: riscv64",
    );
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
  });

  it("rejects non-Linux workspaces before downloading", async () => {
    const { run, sh } = await setup();
    const result = await run({ FAKE_UNAME_S: "Darwin" });
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain(
      "Linux workspaces are required",
    );
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
  });

  it("fails on a checksum mismatch without installing", async () => {
    const { run, sh } = await setup();
    await sh(
      "sed -i 's/^[0-9a-f]*\\(  rc-pade-v0.1.0-linux-amd64\\)/0000000000000000000000000000000000000000000000000000000000000000\\1/' /fixtures/SHA256SUMS",
    );
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain("FAILED");
    expect((await sh(`test -e ${RC_PADE_BIN}`)).exitCode).not.toBe(0);
  });

  it("fails when the asset is missing from SHA256SUMS", async () => {
    const { run, sh } = await setup();
    await sh("sed -i '/linux-amd64/d' /fixtures/SHA256SUMS");
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain(
      "release checksum does not contain rc-pade-v0.1.0-linux-amd64.tar.gz",
    );
    expect((await sh(`test -e ${RC_PADE_BIN}`)).exitCode).not.toBe(0);
  });

  it("does not complete sync when version validation fails", async () => {
    const { run, sh } = await setup();
    await sh(`mkdir -p /build/bad
cat > /build/bad/rc-pade <<'EOF'
#!/bin/sh
echo "$@" >> /tmp/rc-pade.log
if [ "$1" = "bind" ] && [ "$2" = "--help" ]; then
  echo "Usage: rc-pade bind [flags]"
  exit 0
fi
echo "rc-pade v9.9.9"
EOF
chmod 0755 /build/bad/rc-pade
tar -czf /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS`);
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain("version mismatch");
    expect(result.stdout + result.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
  });

  it("exposes outputs compatible with rc-pade-bindings inputs", async () => {
    const { state } = await setup();
    const scripts = state.outputs.scripts.value as string[];
    const command = state.outputs.rc_pade_command.value as string;
    expect(scripts.length).toBeGreaterThan(0);
    expect(scripts.every((name) => /^[A-Za-z0-9._-]+$/.test(name))).toBe(true);
    expect(command).toMatch(/^(~\/|\/)/);
  });

  it("configures shell startup files idempotently", async () => {
    const { run, sh } = await setup();
    await sh(
      "mkdir -p /root/.config/fish && touch /root/.bashrc /root/.zshrc /root/.config/fish/config.fish && rm -f /root/.bash_profile /root/.zprofile",
    );
    expect((await run()).exitCode).toBe(0);
    expect((await run()).exitCode).toBe(0);

    const counts = await sh(`cd /root
for f in .profile .bashrc .zshrc; do
  echo "$f path $(grep -cxF 'export PATH="$HOME/.local/bin:$PATH"' "$f")"
done
f=.config/fish/config.fish
echo "fish path $(grep -cxF 'fish_add_path $HOME/.local/bin' "$f")"`);
    expect(counts.stdout.trim().split("\n")).toEqual([
      ".profile path 1",
      ".bashrc path 1",
      ".zshrc path 1",
      "fish path 1",
    ]);

    const login = await sh(
      "env -i HOME=/root PATH=/usr/bin:/bin bash -lc 'command -v rc-pade'",
    );
    expect(login.stdout.trim()).toBe(RC_PADE_BIN);
  });

  it("keeps credential material out of state and the installer", async () => {
    const { state, instance } = await setup();
    const credentialPattern =
      /token|secret|password|private key|ghp_|github_pat_|gho_|ghs_/i;
    const installer = renderedInstaller(instance.script);
    expect(instance.script).not.toMatch(credentialPattern);
    expect(installer).not.toMatch(credentialPattern);

    const checkValues = (value: unknown): void => {
      if (typeof value === "string")
        expect(value).not.toMatch(credentialPattern);
      else if (Array.isArray(value)) value.forEach(checkValues);
      else if (value && typeof value === "object")
        Object.values(value).forEach(checkValues);
    };
    for (const resource of state.resources) {
      for (const instance of resource.instances) {
        checkValues(instance.attributes);
      }
    }
    checkValues(state.outputs);
  });
});
