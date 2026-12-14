"""Offline regression tests. Run with python3 -m unittest discover -s tests."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import tomllib
import unittest
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


class Sandbox(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="handoff-")
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.bin = self.home / "bin"
        self.bin.mkdir()
        self.cfg = self.home / "Yazi's settings"
        self.env = dict(HOME=str(self.home), TMPDIR=str(self.home),
                        PATH=f"{self.bin}:{os.environ['PATH']}",
                        YAZI_CONFIG_HOME=str(self.cfg), LANG="en_US.UTF-8")

    def command(self, *args, stdin=None):
        result = subprocess.run(args, input=stdin, text=True, capture_output=True,
                                env=self.env, cwd=self.home, timeout=20)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def stub(self, name, script):
        file = self.bin / name
        file.write_text("#!/bin/sh\nset -eu\n" + script)
        file.chmod(0o700)


class Plugin(Sandbox):
    def setUp(self):
        super().setUp()
        plugins = self.cfg / "plugins"
        plugins.mkdir(parents=True)
        (plugins / "handoff.yazi").symlink_to(ROOT)
        self.install_app("Demo Notes")
        self.stub("osascript", 'echo "Unexpected picker" >&2; exit 1')
        # Compile a recorder instead of touching AppKit or the system clipboard.
        self.stub("swiftc", """echo build >> "$TMPDIR/builds"
while [ "$1" != -o ]; do shift; done
cat > "$2" <<'SH'
#!/bin/sh
echo "$1" >> "$TMPDIR/clipboard"
SH
chmod +x "$2"
""")
        self.stub("swift", "exit 1")
        self.stub("open", 'echo "$@" >> "$TMPDIR/opened"')

    def install_app(self, name):
        bundle = self.home / "Applications" / (name + ".app") / "Contents"
        bundle.mkdir(parents=True)
        (bundle / "Info.plist").touch()

    def plugin(self, code):
        self.command("lua", "-", ROOT / "main.lua", stdin="""
local plugin, messages = nil, {}
ya = {
    sync = function(f) return function() return f(plugin) end end,
    notify = function(n)
        if n.level == "error" then error(n.content) end
        table.insert(messages, n.content)
    end,
}
local root = os.getenv("TMPDIR")
package.preload["handoff.config"] = function()
    -- Yazi exposes fields through __index. pairs() only sees the proxy.
    return setmetatable({ __mod = "handoff.config" }, { __index = {
        archive_dir = root .. "/my archives", share_apps = { d = "Demo Notes", m = "Mock Mail" }
    } })
end
cx = { active = { current = { cwd = root }, selected = {} } }
plugin = dofile(arg[1])
local function act(action, ...)
    cx.active.selected = {}
    for i,path in ipairs({...}) do cx.active.selected[i] = {url=path} end
    plugin:entry({args = {action}})
end
""" + code)

    def test_no_home(self):
        self.env.pop("HOME")
        self.plugin('act("copy_file", root .. "/example")')
        self.assertEqual((self.home / "clipboard").read_text().strip(), str(self.home / "example"))

    def test_file_objects_and_hover_fallback(self):
        self.plugin("""
cx.active.current.hovered = { url=root .. "/hover" }
act("copy_file", root .. "/selected")
act("copy_file")
""")
        self.assertEqual((self.home / "clipboard").read_text().splitlines(),
                         [str(self.home / "selected"), str(self.home / "hover")])

    def test_init_settings_override_bundled_config(self):
        self.plugin("""
plugin:setup({share_apps={d="Demo Notes"}, cache_dir=root .. "/swift cache"})
ya.which = function(t)
    for i,v in ipairs(t.cands) do if v.on == "d" then return i end end
end
act("share_menu", root .. "/sample")
""")
        self.assertEqual((self.home / "opened").read_text().strip(), "-a Demo Notes")
        self.assertTrue(any(p.is_file() and os.access(p, os.X_OK)
                            for p in (self.home / "swift cache").iterdir()))

    def test_share_uses_yazi_proxy_and_filters_missing_apps(self):
        self.stub("osascript", 'touch "$TMPDIR/discovery"; echo 1')
        self.plugin("""
ya.which = function(t)
    local found
    for i,v in ipairs(t.cands) do
        assert(v.on ~= "m", "absent app")
        if v.on == "d" and v.desc:find("Demo Notes") and v.desc:find("⌘V") then found = i end
    end
    return assert(found, "bundled app missing")
end
act("share_menu", root .. "/file")
assert(messages[#messages]:find("⌘V") and messages[#messages]:find("Demo Notes"))
""")
        self.assertEqual((self.home / "opened").read_text().strip(), "-a Demo Notes")
        self.assertFalse((self.home / "discovery").exists(), "avoid delaying the next key")

    def test_more_apps_picker_handles_spaces_and_apostrophes(self):
        self.stub("osascript", """echo "/Volumes/External/O'Brien Notes.app/" """)
        self.plugin("""
ya.which = function(t)
    for i,v in ipairs(t.cands) do if v.on == "o" then return i end end
end
act("share_menu", root .. "/file")
assert(messages[#messages]:find("⌘V in O'Brien Notes", 1, true))
""")
        self.assertEqual((self.home / "opened").read_text().strip(), "-a /Volumes/External/O'Brien Notes.app")

    def test_picker_cancellation_does_not_touch_clipboard(self):
        self.stub("osascript", 'echo "User canceled. (-128)" >&2; exit 1')
        self.plugin("""
ya.which = function(t)
    for i,v in ipairs(t.cands) do if v.on == "o" then return i end end
    error("missing app picker")
end
act("share_menu", root .. "/file")
""")
        self.assertFalse((self.home / "clipboard").exists())
        self.assertFalse((self.home / "opened").exists())

    def test_copy_feedback(self):
        self.plugin("""
act("copy_file", root .. "/a", root .. "/b")
assert(messages[#messages]:find("Copied 2 items"))
act("copy_file", root .. "/a")
assert(messages[#messages]:find("Copied 1 item "))
""")

    def test_zip_feedback_only_after_copy_succeeds(self):
        (self.home / "a").write_text("hello")
        self.stub("swiftc", "exit 1")
        self.plugin("""
local failed = false
ya.notify = function(n)
    if n.level == "error" then failed = true end
    assert(not n.content:find("ZIP copied") and not n.content:find("successfully"))
end
act("smart_zip", root .. "/a")
assert(failed)
""")

    def test_utf8_zip_and_size_feedback(self):
        folder = self.home / "项目"
        folder.mkdir()
        (folder / "说明🎨.txt").write_text("你好")
        for name in ["@data", "-C"]:
            (self.home / name).touch()
        self.plugin("""
act("smart_zip", root .. "/项目")
assert(messages[#messages]:match("ZIP copied.*1 item.*%d+ [%a]*B"))
act("smart_zip", root .. "/项目/说明🎨.txt", root .. "/@data", root .. "/-C")
assert(messages[#messages]:match("ZIP copied.*3 items.*%d+ [%a]*B"))
""")
        first, second = (self.home / "clipboard").read_text().splitlines()
        for path, names in [(first, ["项目/", "项目/说明🎨.txt"]),
                            (second, ["项目/说明🎨.txt", "@data", "-C"])]:
            self.assertTrue(Path(path).is_relative_to(self.home / "my archives"))
            with ZipFile(path) as z:
                self.assertCountEqual(z.namelist(), names)
                self.assertTrue(z.getinfo(names[0]).flag_bits & 0x800)
                self.assertIsNone(z.testzip())

    def test_cache_cleanup_leaves_other_files_alone(self):
        cache = self.home / "Library/Caches/handoff.yazi"
        cache.mkdir(parents=True)
        old = cache / "0123456789abcdef-120"
        other = cache / "keep"
        t = time.time() - 12 * 86400
        for path in [old, other]:
            path.touch()
            os.utime(path, (t, t))
        self.plugin('act("copy_file", root .. "/file")')
        for _ in range(100):
            if not old.exists():
                break
            time.sleep(0.01)
        self.assertFalse(old.exists())
        self.assertTrue(other.exists())

    def test_precompile_is_optional_and_shared_with_runtime(self):
        self.command("bash", ROOT / "setup.sh", stdin="n\nn\n")
        self.assertFalse((self.home / "builds").exists())
        self.command("bash", ROOT / "setup.sh", "--precompile", stdin="")
        self.assertFalse((self.cfg / "keymap.toml").exists())
        self.assertFalse((self.home / "clipboard").exists())
        self.assertEqual((self.home / "builds").read_text().splitlines(), ["build"] * 2)
        self.plugin("""
plugin:setup({airdrop_timeout_seconds=42})
act("copy_file", root .. "/sample")
ya.which = function(t) return 1 end
act("share_menu", root .. "/sample")
""")
        self.assertEqual((self.home / "builds").read_text().splitlines(), ["build"] * 2)

    def test_setup_can_precompile_without_keymap_changes(self):
        self.command("bash", ROOT / "assets/setup.sh", stdin="n\ny\n")
        self.assertFalse((self.cfg / "keymap.toml").exists())
        self.assertEqual((self.home / "builds").read_text().splitlines(), ["build"] * 2)
        self.assertFalse((self.home / "clipboard").exists())

    def test_precompile_respects_custom_cache(self):
        cache = self.home / "custom cache"
        self.command("bash", ROOT / "setup.sh", "--precompile", cache)
        self.plugin("""
plugin:setup({cache_dir=root .. "/custom cache"})
act("copy_file", root .. "/file")
assert(#messages == 1 and messages[1]:find("Copied"))
""")
        self.assertEqual((self.home / "builds").read_text().splitlines(), ["build"] * 2)

    def test_on_demand_build_explains_wait_only_once(self):
        self.plugin("""
act("copy_file", root .. "/sample")
assert(messages[1]:find("First use"))
messages = {}
act("copy_file", root .. "/sample")
assert(#messages == 1 and messages[1]:find("Copied"))
""")

    def test_open_menu_selects_folder_or_files(self):
        self.plugin("""
local choice = "f"
ya.which = function(t)
    for _,v in ipairs(t.cands) do assert(utf8.len(v.desc) <= 12, v.desc) end
    for i,v in ipairs(t.cands) do if v.on == choice then return i end end
    error("missing choice")
end
act("open_menu")
choice = "o"
local emitted
ya.emit = function(cmd, opts)
    assert(cmd == "shell" and opts.block)
    assert(opts[1]:find("assets/open_with.zsh", 1, true))
    assert(opts[1]:find("%s", 1, true) and not opts[1]:find("%h", 1, true))
    emitted = true
end
act("open_menu", root .. "/file")
assert(emitted)
""")
        self.assertEqual((self.home / "opened").read_text().strip(), str(self.home))

    def test_custom_editor_name(self):
        self.plugin('plugin:entry({args={"open_app", "My Editor"}})')
        self.assertTrue((self.home / "opened").exists())
        self.assertEqual((self.home / "opened").read_text().strip(), f"-a My Editor {self.home}")

    def test_airdrop_key_stays_unambiguous(self):
        self.plugin("""
plugin:setup({share_apps={a="Another App", m="Demo Notes"}})
ya.which = function(t)
    assert(#t.cands == 3)
    assert(t.cands[1].on == "a" and t.cands[1].desc == "AirDrop")
end
act("share_menu", root .. "/a file")
""")

    def test_two_archives_same_minute_do_not_share_contents(self):
        for name in ["one", "two", "-three", "four's file"]:
            (self.home / name).write_text(name)
        self.plugin("""
os.date = function() return "0319_1500" end
act("smart_zip", root .. "/one", root .. "/two")
act("smart_zip", root .. "/-three", root .. "/four's file")
""")
        first, second = (self.home / "clipboard").read_text().splitlines()
        self.assertNotEqual(first, second)
        for archive, names in [(first, ["one", "two"]), (second, ["-three", "four's file"])]:
            with ZipFile(archive) as z:
                self.assertCountEqual(z.namelist(), names)

    def test_missing_selection_does_not_copy_a_partial_zip(self):
        (self.home / "kept").touch()
        self.plugin("""
local failed = false
ya.notify = function(n) if n.level == "error" then failed = true end end
act("smart_zip", root .. "/kept", root .. "/removed")
assert(failed, "the user should be told that archiving failed")
""")
        self.assertFalse((self.home / "clipboard").exists())
        self.assertEqual(list(self.home.rglob("*.zip")), [])

    def test_share_keeps_sibling_folders_without_absolute_paths(self):
        self.install_app("Mock Mail")
        for name in ("folder A", "folder B"):
            p = self.home / name
            p.mkdir()
            (p / "hello").write_text(name)
        self.plugin("""
ya.which = function(t)
    for i,v in ipairs(t.cands) do if v.desc:find("Mock Mail") then return i end end
end
act("share_menu", root .. "/folder A/hello", root .. "/folder B")
""")
        with ZipFile((self.home / "clipboard").read_text().strip()) as z:
            self.assertCountEqual(z.namelist(), ["folder A/hello", "folder B/", "folder B/hello"])

    def test_open_uses_hovered_directory_or_cwd(self):
        self.plugin("""
cx.active.current.hovered = {url=root .. "/a b", cha={is_dir=true}}
act("open_winc")
cx.active.current.hovered.cha.is_dir = false
act("open_finder")
""")
        self.assertEqual((self.home / "opened").read_text().splitlines(),
                         [f"-a winc {self.home}/a b", str(self.home)])

    def test_extract_preserves_existing_files(self):
        (self.home / "keep").write_text("original")
        with ZipFile(self.home / "data.ZIP", "w") as z:
            z.writestr("keep", "replacement")
            z.writestr("new", "hello")
        self.plugin('act("extract_here", root .. "/data.ZIP")')
        self.assertEqual((self.home / "keep").read_text(), "original")
        self.assertTrue((self.home / "new").exists())


class Sync(Sandbox):
    def setUp(self):
        super().setUp()
        ssh = self.home / ".ssh"
        ssh.mkdir()
        (ssh / "config").write_text("Host dev staging # my note\nInclude ~/.ssh/conf/*.inc # more\n")
        (ssh / "conf").mkdir()
        (ssh / "conf" / "foo.inc").write_text("  Host alias *.example !ignore dev\n")
        (self.home / "remote").mkdir()
        self.env["HANDOFF_STATE_ROOT"] = str(self.home / "state")

    def sync(self, *paths):
        # Join arguments as ssh does, and run only the fixed listing script locally.
        self.command("/bin/zsh", "-f", "-c", r"""
fzf() {
    if [[ "$*" == *host\>* ]]; then
        cat > "$HOME/hosts"
        print dev
    else
        cat >/dev/null
        print -r -- '[Use this directory]'
    fi
}
ssh() {
    print -rl -- "$@" > "$HOME/listing-args"
    while (( $# )) && [[ "$1" != dev ]]; do shift; done
    shift || return 1
    print "example ssh warning" >&2
    if [[ -n "${TEST_BANNER:-}" ]]; then print -r -- "$TEST_BANNER"; fi
    HOME="$HOME/remote" sh -c "$*"
}
rsync() {
    if [[ -n "${TEST_TRANSFER:-}" ]]; then
        [[ "$2" == -e && "$3" == "ssh "* ]] || return 1
        # Use the system rsync on both ends, substituting only its transport.
        command /usr/bin/rsync "$1" -e "$HOME/bin/${3}" "${@[4,-1]}"
        return
    fi
    while (( $# )) && [[ "$1" != -- ]]; do shift; done
    shift
    print -rl -- "${@[1,-2]}" > "$HOME/sources"
    sh -c "printf '%s' ${${@[-1]}#dev:}" > "$HOME/dest"
}
pbcopy() { cat > "$HOME/copied"; }
read() { if [[ "$1" == -sk ]]; then return 0; fi; builtin read "$@"; }
script=$1; shift
source "$script"
""", "test", ROOT / "remote_sync.zsh", *paths)

    def test_host_comments_and_includes(self):
        ssh = self.home / ".ssh"
        (ssh / "conf/foo.inc").write_text('Host alias *.example !ignore dev\nInclude "team #1"\n')
        (ssh / "team #1").write_text("Host ops # comment\n")
        self.sync("/local/file")
        self.assertCountEqual((self.home / "hosts").read_text().splitlines(),
                              ["dev", "staging", "alias", "ops"])

    def test_legacy_binding_does_not_upload_unselected_hover(self):
        self.env["YAZI_ID"] = "1234"
        self.sync("/unselected", "/chosen")
        self.assertEqual((self.home / "sources").read_text().splitlines(), ["/chosen"])

    def test_exact_deduplication(self):
        self.sync("/local/My Files", "/local/My", "/local/My Files")
        self.assertEqual((self.home / "sources").read_text().splitlines(),
                         ["/local/My Files", "/local/My"])

    def test_debug_disabled_does_not_create_log(self):
        self.sync("/local/file")
        self.assertFalse((self.home / "handoff-remote-sync-debug.log").exists())

    def test_login_output_cannot_become_the_destination(self):
        self.env["TEST_BANNER"] = "Welcome to the server"
        self.sync("/local/file")
        self.assertEqual((self.home / "dest").read_text(), str(self.home / "remote"))

    def test_remote_paths_round_trip(self):
        for folder in ["My Files", "artist's $design", "中文 文件"]:
            with self.subTest(folder=folder):
                dest = self.home / "remote" / folder
                dest.mkdir()
                state = self.home / "state/yazi/handoff/remote_sync_last.tsv"
                state.parent.mkdir(parents=True, exist_ok=True)
                state.write_text(f"dev\t{dest}\n")
                self.sync("/local/photo 1")
                self.assertEqual((self.home / "dest").read_text(), str(dest))
                self.assertEqual((self.home / "copied").read_text(), str(dest / "photo 1"))

    def test_custom_config_used_for_browsing_and_transfer(self):
        config = self.home / "user's ssh config"
        config.write_text("Host dev\n")
        self.env.update(HANDOFF_SSH_CONFIG_PATH=str(config), TEST_TRANSFER="1")
        self.stub("ssh", r"""
printf '%s\n' "$@" > "$HOME/transfer-args"
while [ "$1" != dev ]; do shift; done
shift
exec sh -c "$*"
""")
        src = self.home / "local file"
        src.write_text("hello")
        dest = self.home / "remote" / "artist's $design"
        dest.mkdir()
        state = self.home / "state/yazi/handoff/remote_sync_last.tsv"
        state.parent.mkdir(parents=True)
        state.write_text(f"dev\t{dest}\n")
        self.sync(str(src))
        self.assertEqual((dest / src.name).read_text(), "hello")
        for name in ["listing-args", "transfer-args"]:
            args = (self.home / name).read_text().splitlines()
            self.assertIn("-F", args)
            self.assertEqual(args[args.index("-F") + 1], str(config))


class Setup(Sandbox):
    @unittest.skipUnless(shutil.which("ya"), "requires Yazi's ya CLI")
    def test_package_contains_runnable_installer_and_actions(self):
        # Feed ya a local Git fixture, with all network transports disabled.
        repo = self.home / "repo"
        shutil.copytree(ROOT, repo, ignore=shutil.ignore_patterns(".git", "tests"), symlinks=True)
        self.env.update(GIT_ALLOW_PROTOCOL="file", XDG_CACHE_HOME=str(self.home / "cache"))
        self.command("git", "init", "-q", "-b", "main", repo)
        self.command("git", "-C", repo, "add", ".")
        self.command("git", "-C", repo, "-c", "user.name=Test", "-c", "user.email=t@example.org",
                     "commit", "-qm", "Local package")
        for suffix in ["", ".git"]:
            self.command("git", "config", "--global", "--add", f"url.{repo.as_uri()}.insteadOf",
                         "https://github.com/Jet-SI/handoff.yazi" + suffix)
        self.command("ya", "pkg", "add", "Jet-SI/handoff")
        assets = self.cfg / "plugins/handoff.yazi/assets"
        self.assertTrue((assets / "setup.sh").is_file())
        self.command("bash", assets / "setup.sh", stdin="y\n")
        bindings = tomllib.loads((self.cfg / "keymap.toml").read_text())["mgr"]["prepend_keymap"]
        self.assertEqual([k["on"] for k in bindings if k["run"] == "plugin handoff -- open_menu"],
                         [["\\", "o"]])
        for name in ["clipboard.swift", "airdrop.swift", "swift-helper.sh"]:
            self.assertTrue((assets / name).is_file())
        for script in ["open_with.zsh", "remote_sync.zsh"]:
            self.command("zsh", "-fn", assets / script)
        run = next(k["run"] for k in bindings if "remote_sync.zsh" in k["run"])
        self.assertIn("%s", run)
        self.assertNotIn("%h", run)

    def install(self):
        self.command("bash", ROOT / "setup.sh", stdin="y\n")
        keymap = self.cfg / "keymap.toml"
        self.assertTrue(keymap.exists(), "setup did not create a keymap in YAZI_CONFIG_HOME")
        return tomllib.loads(keymap.read_text())["mgr"]["prepend_keymap"]

    def test_fresh_install_and_rerun(self):
        first = self.install()
        self.assertIn("plugin handoff -- extract_here", [k["run"] for k in first])
        self.assertEqual(len(first), 6)
        self.assertTrue(all(len(k["desc"]) <= 12 for k in first))
        self.assertEqual(first, self.install())

    def test_setup_keeps_existing_open_chords_reachable(self):
        self.cfg.mkdir()
        (self.cfg / "keymap.toml").write_text(r'''[[mgr.prepend_keymap]]
on = ["\\", "o", "f"]
run = "plugin handoff -- open_finder"
''')
        keys = self.install()
        self.assertIn(["\\", "o", "f"], [k["on"] for k in keys])
        self.assertNotIn(["\\", "o"], [k["on"] for k in keys])

    def test_inline_keymap_is_preserved_if_append_would_break_toml(self):
        self.cfg.mkdir()
        keymap = self.cfg / "keymap.toml"
        original = '[mgr]\nprepend_keymap = [{ on = "z", run = "my-action" }]\n'
        keymap.write_text(original)
        result = subprocess.run(["bash", ROOT / "setup.sh"], input="y\n", text=True,
                                capture_output=True, env=self.env, cwd=self.home, timeout=10)
        self.assertEqual(keymap.read_text(), original)
        self.assertNotEqual(result.returncode, 0)

    def test_custom_bindings_and_conflicts_are_preserved(self):
        self.cfg.mkdir()
        (self.cfg / "keymap.toml").write_text(r'''[[mgr.prepend_keymap]]
on = ["x", "x"]
run = "plugin handoff -- smart_zip"
[[mgr.prepend_keymap]]
on = ["\\", "c"]
run = "my-copy"
''')
        keys = self.install()
        self.assertEqual([k["run"] for k in keys if k["on"] == ["\\", "c"]], ["my-copy"])
        self.assertEqual([k["on"] for k in keys if k["run"] == "plugin handoff -- smart_zip"],
                         [["x", "x"]])
        self.assertIn("plugin handoff -- extract_here", [k["run"] for k in keys])
