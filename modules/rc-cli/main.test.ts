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
  "https://github.com/runtimeconditions/rc-cli/releases/download/v0.6.3";
const MODULE_DIR = "/root/.coder-modules/after-certainty/rc-cli";
const SYNC_NAME = "after-certainty-rc-cli-install_script";
const RC_BIN = "/root/.local/bin/rc";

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
for version in 0.6.3 0.6.2; do
  for arch in amd64 arm64; do
    dir="/build/$version/$arch"
    mkdir -p "$dir/bin"
    cat > "$dir/bin/rc" <<'EOF'
#!/bin/sh
echo "$@" >> /tmp/rc.log
echo "rc version __TEST_RC_VERSION__"
EOF
    sed -i "s/__TEST_RC_VERSION__/v$version/g" "$dir/bin/rc"
    chmod 0755 "$dir/bin/rc"
    tar -czf "/fixtures/rc-cli_"$version"_linux_"$arch".tar.gz" -C "$dir" .
  done
done
cd /fixtures && sha256sum rc-cli_*.tar.gz > SHA256SUMS
`;

let cleanupFunctions: (() => Promise<void>)[] = [];
afterEach(async () => {
  const cleanups = cleanupFunctions.reverse();
  cleanupFunctions = [];
  for (const cleanup of cleanups) {
    await cleanup();
  }
});

const setup = async (
  vars: Record<string, string> = {},
  customEnv: Record<string, string> = {},
) => {
  const state = await runTerraformApply(
    import.meta.dir,
    {
      ...requiredVars,
      ...vars,
    },
    customEnv,
  );
  const instance = findResourceInstance(
    state,
    "coder_script",
    "install_script",
  );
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
      writeFile("/tmp/run.sh", instance.script, "0644"),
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

describe("rc-cli", () => {
  beforeAll(async () => {
    await runTerraformInit(import.meta.dir);
  });

  testRequiredVariables(import.meta.dir, requiredVars);

  it("uses coder-utils install orchestration and preserves the rendered installer", async () => {
    const { state, instance, id, run, sh } = await setup();
    expect(
      state.resources
        .filter((resource) => resource.type === "coder_script")
        .map((resource) => [resource.module, resource.name]),
    ).toEqual([["module.coder_utils", "install_script"]]);
    expect(instance.agent_id).toBe(requiredVars.agent_id);
    expect(state.outputs.scripts.value).toEqual([SYNC_NAME]);
    expect(state.outputs.executable_path.value).toBe("~/.local/bin/rc");
    expect(state.outputs.rc_version.value).toBe("v0.6.3");

    const attributes = state.resources.find(
      (resource) => resource.type === "coder_script",
    )!.instances[0].attributes;
    expect(attributes.display_name).toBe("RC CLI: Install Script");
    expect(attributes.run_on_start).toBe(true);
    expect(attributes.start_blocks_login).toBe(false);

    const template = await readFile(
      `${import.meta.dir}/scripts/install.sh.tftpl`,
      "utf8",
    );
    expect(renderedInstaller(instance.script)).toBe(
      template
        .replace("${RC_VERSION_RAW}", "0.6.3")
        .replace("${RC_VERSION}", "v0.6.3")
        .replaceAll("$${", "${"),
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
    expect(result.stdout).toContain("installing rc-cli v0.6.3");
    expect(result.stdout).toContain("rc version v0.6.3");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-cli_0.6.3_linux_amd64.tar.gz`,
    ]);

    const mode = await sh(`stat -c %a "$(readlink -f ${RC_BIN})"`);
    expect(mode.stdout.trim()).toBe("755");
    expect((await sh(`readlink -f ${RC_BIN}`)).stdout.trim()).toContain(
      "/releases/rc-cli-0.6.3/bin/rc",
    );
  });

  it("selects the arm64 release on aarch64", async () => {
    const { run, sh } = await setup();
    const result = await run({ FAKE_UNAME_M: "aarch64" });
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("(linux/arm64)");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-cli_0.6.3_linux_arm64.tar.gz`,
    ]);
  });

  it("skips re-download on restart when the artifact digest matches", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh("rm -f /tmp/curl.log /tmp/rc.log");
    const second = await run();
    expect(second.exitCode).toBe(0);
    expect(second.stdout).toContain("already installed");
    expect((await sh("cat /tmp/curl.log")).stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
    ]);
    expect((await sh("cat /tmp/rc.log")).stdout.trim()).toBe("--version");
  });

  it("supports an explicitly pinned older release", async () => {
    const { run, sh } = await setup({ rc_version: "0.6.2" });
    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("rc version v0.6.2");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      "https://github.com/runtimeconditions/rc-cli/releases/download/v0.6.2/SHA256SUMS",
      "https://github.com/runtimeconditions/rc-cli/releases/download/v0.6.2/rc-cli_0.6.2_linux_amd64.tar.gz",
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
      "sed -i 's/^[0-9a-f]*\\(  rc-cli_0.6.3_linux_amd64\\)/0000000000000000000000000000000000000000000000000000000000000000\\1/' /fixtures/SHA256SUMS",
    );
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain("FAILED");
    expect((await sh(`test -e ${RC_BIN}`)).exitCode).not.toBe(0);
  });

  it("fails when the asset is missing from SHA256SUMS", async () => {
    const { run, sh } = await setup();
    await sh("sed -i '/linux_amd64/d' /fixtures/SHA256SUMS");
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain(
      "release checksum does not contain rc-cli_0.6.3_linux_amd64.tar.gz",
    );
    expect((await sh(`test -e ${RC_BIN}`)).exitCode).not.toBe(0);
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
echo "fish path $(grep -cxF 'fish_add_path $HOME/.local/bin' "$f")"
for f in .bash_profile .zprofile; do
  if [ -e "$f" ]; then echo "$f created"; fi
done`);
    expect(counts.stdout.trim().split("\n")).toEqual([
      ".profile path 1",
      ".bashrc path 1",
      ".zshrc path 1",
      "fish path 1",
    ]);

    const login = await sh(
      "env -i HOME=/root PATH=/usr/bin:/bin bash -lc 'command -v rc'",
    );
    expect(login.stdout.trim()).toBe(RC_BIN);
  });

  it("keeps credential material out of state and the installer", async () => {
    const coderSession = "test-only-coder-session-token";
    const { state, instance, id, run } = await setup(
      {},
      {
        CODER_WORKSPACE_OWNER_SESSION_TOKEN: coderSession,
      },
    );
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
    const owner = state.resources.find(
      (resource) =>
        resource.module === "module.coder_utils" &&
        resource.mode === "data" &&
        resource.type === "coder_workspace_owner",
    );
    expect(owner).toBeDefined();
    expect(owner!.instances[0].attributes.session_token).toBe(coderSession);
    for (const resource of state.resources) {
      for (const instance of resource.instances) {
        const { session_token, ...attributes } = instance.attributes;
        if (resource === owner) {
          expect(session_token).toBe(coderSession);
          expect(attributes.ssh_private_key).toBe("");
          if ("oidc_access_token" in attributes)
            expect(attributes.oidc_access_token).toBe("");
        } else checkValues(session_token);
        checkValues(attributes);
      }
    }
    checkValues(state.outputs);
    expect((await run()).exitCode).toBe(0);
    expect(
      await readFileContainer(id, `${MODULE_DIR}/logs/install.log`),
    ).not.toMatch(credentialPattern);
  });
});
