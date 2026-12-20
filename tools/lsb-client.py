#!/usr/bin/env python3
"""A throwaway vana-client profile for the local LandSandBoat server, and its account and GM character.

Usage: lsb-client.py setup|play|path [options]   (see --help; the Makefile's lsb-play and lsb-client run it)

  setup   make the profile folder, the account and the character (each only if missing), and make the character a GM
  play    setup, then start the client logged in as that character (blocks until the game closes)
  path    print the profile folder

The profile folder (--dir, default ~/.cache/vana-cutscenes/client) is junk: delete it at any time and the next run
makes it again. Nothing in it is the player's, and the settings sync never looks at it. It holds:

  config.json   a copy of the player's config pointed at 127.0.0.1, without saved logins; the client is started
                with FFXI_CONFIG naming it, which also puts its log, chat history, certificate pins and mod-data
                beside it
  mod-data/     a copy of the player's mod settings, taken once
  game/         the player's game folder as links, except FINAL FANTASY XI/USER: the client keeps macros and other
                per-character files there by character id, and the local character's stay here
  account.json  the local account's name and password (fixed and public: the server is on 127.0.0.1 only)

Python 3 standard library only.
"""
import argparse
import json
import os
import shutil
import socket
import ssl
import subprocess
import sys

HOST = "127.0.0.1"
AUTH_PORT = 54231
ACCOUNT = "cutscenes"
MOD = "mod-dev-utils"
PASSWORD = "cutscenes"
FFXI = "FINAL FANTASY XI"
# src/login/auth_session.h: the commands, and the replies to them.
LOGIN, CREATE = 0x10, 0x20
OK_LOGIN, OK_CREATE, TAKEN = 0x01, 0x03, 0x04


def die(msg):
    sys.exit(f"lsb-client: {msg}")


def default_config():
    if sys.platform == "darwin":
        base = os.path.expanduser("~/Library/Application Support")
    else:
        base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(base, "vana-client", "config.json")


def default_data(config):
    """The client's data folder: the config's own on macOS, ~/.local/share/vana-client on Linux."""
    if sys.platform == "darwin":
        return os.path.dirname(config)
    base = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
    return os.path.join(base, "vana-client")


# --- the profile folder ----------------------------------------------------------------------------------------------

def link_tree(src, dst, keep=()):
    """dst holds a link to each entry of src; names in `keep` are left as dst's own. Links to entries gone from src go."""
    os.makedirs(dst, exist_ok=True)
    names = set(os.listdir(src))
    for name in os.listdir(dst):
        p = os.path.join(dst, name)
        if os.path.islink(p) and (name not in names or name in keep or os.readlink(p) != os.path.join(src, name)):
            os.remove(p)
    for name in names - set(keep):
        p = os.path.join(dst, name)
        if not os.path.lexists(p):
            os.symlink(os.path.join(src, name), p)


def make_profile(a):
    if not os.path.isfile(a.config):
        die(f"no client config at {a.config}: start vana-client once (make game in the workspace), or pass --config")
    with open(a.config) as f:
        cfg = json.load(f)
    game = cfg.get("game_dir") or ""
    if not os.path.isdir(os.path.join(game, FFXI)):
        die(f"the config's game_dir ({game!r}) has no '{FFXI}' folder: run make game in the workspace")
    if os.path.realpath(game).startswith(os.path.realpath(a.dir) + os.sep):
        die(f"{a.config} is itself a profile of this tool: pass the player's config with --config")

    os.makedirs(a.dir, exist_ok=True)
    junk_game = os.path.join(a.dir, "game")
    link_tree(game, junk_game, keep=(FFXI,))
    link_tree(os.path.join(game, FFXI), os.path.join(junk_game, FFXI), keep=("USER",))
    os.makedirs(os.path.join(junk_game, FFXI, "USER"), exist_ok=True)

    path = os.path.join(a.dir, "config.json")
    if a.fresh or not os.path.exists(path):
        cfg.update(server=HOST, username=ACCOUNT, pol_id="", logins=[], saved_password="", remember_password=False,
                   trust_token="", server_game_dirs={}, game_dir=junk_game, installed=True,
                   auth_port=AUTH_PORT, data_port=54230, view_port=54001, profile_port=51220, irc_port=51240)
        cfg.pop("login_game_dir", None)
        with open(path, "w") as f:
            json.dump(cfg, f, indent=2)
        print(f"profile: wrote {path} (from {a.config})")
    else:
        # The game folder may have moved; everything else is the profile's own from here on.
        with open(path) as f:
            mine = json.load(f)
        if mine.get("game_dir") != junk_game:
            mine["game_dir"] = junk_game
            with open(path, "w") as f:
                json.dump(mine, f, indent=2)

    # The cutscene browser is this mod: on in the profile whatever the player's own list says.
    with open(path) as f:
        mine = json.load(f)
    mods = mine.setdefault("mods", [])
    entry = next((m for m in mods if m.get("name") == MOD), None)
    if entry is None or not entry.get("enabled"):
        if entry is None:
            mods.append({"name": MOD, "enabled": True})
        else:
            entry["enabled"] = True
        with open(path, "w") as f:
            json.dump(mine, f, indent=2)
        print(f"profile: switched {MOD} on")

    mod_data = os.path.join(a.dir, "mod-data")
    src = os.path.join(a.data, "mod-data")
    if a.fresh and os.path.isdir(mod_data):
        shutil.rmtree(mod_data)
    if not os.path.exists(mod_data) and os.path.isdir(src):
        shutil.copytree(src, mod_data)
        print(f"profile: copied the mod settings from {src}")

    # The cutscene browser (//cs) says the GM commands itself, which needs the actions permission, and ends the
    # server's own zone-in events with the event-end packet, which needs packets.write. They are given in the
    # profile only: the player's own grants are theirs to give.
    grants_path = os.path.join(mod_data, "grants.json")
    grants = {}
    if os.path.isfile(grants_path):
        with open(grants_path) as f:
            grants = json.load(f)
    wanted = {"actions", "packets.write"}
    if not wanted <= set(grants.get(MOD, [])):
        grants[MOD] = sorted(set(grants.get(MOD, [])) | wanted)
        os.makedirs(mod_data, exist_ok=True)
        with open(grants_path, "w") as f:
            json.dump(grants, f, indent=2)
        print(f"profile: gave {MOD} the actions and packets.write permissions (for //cs)")

    creds = os.path.join(a.dir, "account.json")
    with open(os.open(creds, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump({"username": ACCOUNT, "password": PASSWORD}, f)
    return path, creds


# --- the server ------------------------------------------------------------------------------------------------------

def sql(a, query):
    # The Makefile's DOCKER: docker, or podman where there is no docker.
    docker = os.environ.get("DOCKER") or ("docker" if shutil.which("docker") else "podman")
    cmd = [docker, "compose", "-f", a.compose, "exec", "-T", "database", "mariadb", "-uxiadmin", "-ppassword", "xidb",
           "-N", "-e", query]
    # The compose file needs LSB_MODULES set to be read at all; exec uses none of its mounts.
    env = dict(os.environ)
    env.setdefault("LSB_MODULES", "/nonexistent")
    r = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if r.returncode != 0:
        die(f"the local server's database did not answer (make lsb-up first?): {r.stderr.strip()}")
    return r.stdout.strip()


def auth(command):
    """One request to xi_connect's auth port, as the client's net/auth.rs sends it: JSON over TLS, a JSON reply."""
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE  # a self-signed certificate on this machine's own loopback
    req = {"username": ACCOUNT, "password": PASSWORD, "otp": 0, "new_password": "", "version": [3, 0, 0],
           "command": command}
    try:
        with ctx.wrap_socket(socket.create_connection((HOST, AUTH_PORT), timeout=10), server_hostname=HOST) as s:
            s.sendall(json.dumps(req).encode())
            reply = s.recv(8192)
    except OSError as e:
        die(f"no answer from the local server on {HOST}:{AUTH_PORT} (make lsb-up first?): {e}")
    try:
        return int(json.loads(reply.decode()).get("result", 0))
    except (ValueError, AttributeError):
        die(f"the local server's reply was not understood: {reply[:80]!r}")


def make_account(a):
    if sql(a, f"SELECT COUNT(*) FROM accounts WHERE login = '{ACCOUNT}'") == "0":
        # A server without the account is a new one (or wiped): its certificate may be new too, so drop the pins.
        pins = os.path.join(a.dir, "known_servers.json")
        if os.path.exists(pins):
            os.remove(pins)
        r = auth(CREATE)
        if r != OK_CREATE:
            die(f"the server did not create the account '{ACCOUNT}' (reply {r:#x})")
        print(f"account: created '{ACCOUNT}'")
    r = auth(LOGIN)
    if r != OK_LOGIN:
        die(f"the account '{ACCOUNT}' is there but its password is not this tool's (reply {r:#x}): "
            f"make lsb-wipe CONFIRM=1 starts the server over")


def client(a, config, args, **kw):
    if not os.path.isfile(a.bin):
        die(f"no client at {a.bin}: build it (make build, or make app on macOS, in the workspace) or pass CLIENT_BIN=...")
    env = dict(os.environ, FFXI_CONFIG=config)
    return subprocess.run([a.bin, *args], env=env, **kw)


def make_character(a, config, creds):
    owner = sql(a, f"SELECT a.login FROM chars c JOIN accounts a ON a.id = c.accid WHERE c.charname = '{a.char}'")
    if owner and owner != ACCOUNT:
        die(f"the character name {a.char} is taken by the account '{owner}': pick another with CHAR=...")
    if not owner:
        args = ["login", "--credentials", creds, "--create-char", a.char]
        for k in ("race", "face", "size", "job", "nation"):
            if getattr(a, k) is not None:
                args += [f"--{k}", str(getattr(a, k))]
        r = client(a, config, args, capture_output=True, text=True)
        if r.returncode != 0 or sql(a, f"SELECT COUNT(*) FROM chars WHERE charname = '{a.char}'") != "1":
            die(f"the character {a.char} was not created:\n{r.stdout}{r.stderr}")
        print(f"character: created {a.char}")
    sql(a, f"UPDATE chars SET gmlevel = {a.level} WHERE charname = '{a.char}'")
    print(f"character: {a.char} is GM level {a.level}")


def setup(a):
    config, creds = make_profile(a)
    make_account(a)
    make_character(a, config, creds)
    return config, creds


def play(a):
    config, creds = setup(a)
    if subprocess.run(["pgrep", "-x", "vana-client"], capture_output=True).returncode == 0:
        die("vana-client is already running: close it first")
    print(f"starting vana-client as {a.char} on the local server; profile and log in {a.dir}")
    # FFXI_TEST_WINDOW: a run with --credentials is a test drive to the client, which otherwise opens it in a plain
    # window whatever the config's window mode is.
    os.environ["FFXI_TEST_WINDOW"] = "1"
    cwd = os.path.dirname(a.bin) if a.cwd is None else a.cwd
    sys.stdout.flush()
    return client(a, config, ["play", "--credentials", creds, "--character", a.char], cwd=cwd).returncode


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=("setup", "play", "path"))
    ap.add_argument("--dir", default=os.path.expanduser("~/.cache/vana-cutscenes/client"), help="the profile folder")
    ap.add_argument("--config", default=default_config(), help="the player's config.json, copied into the profile")
    ap.add_argument("--data", help="the client's data folder (its mod-data is copied once)")
    ap.add_argument("--bin", default=os.path.join(here, "..", "..", "vana-client", "target", "release", "vana-client"),
                    help="the vana-client binary")
    ap.add_argument("--cwd", help="the folder the client is started in (default: the binary's)")
    ap.add_argument("--compose", default=os.path.join(here, "..", "docker", "compose.yml"))
    ap.add_argument("--char", default="Cutscene", help="the character's name")
    ap.add_argument("--level", type=int, default=5, choices=range(6), help="its GM level")
    ap.add_argument("--fresh", action="store_true", help="take config.json and mod-data from the player's again")
    for k in ("race", "face", "size", "job", "nation"):
        ap.add_argument(f"--{k}", type=int, help="for a new character (the client's `login --help` has the defaults)")
    a = ap.parse_args()
    a.dir, a.config, a.bin = (os.path.abspath(p) for p in (a.dir, a.config, a.bin))
    a.data = os.path.abspath(a.data) if a.data else default_data(a.config)
    if not (3 <= len(a.char) <= 15 and a.char.isascii() and a.char.isalpha()):
        die("the character name is 3 to 15 letters")
    a.char = a.char.capitalize()
    if a.cmd == "path":
        print(a.dir)
        return 0
    if a.cmd == "setup":
        setup(a)
        return 0
    return play(a)


if __name__ == "__main__":
    sys.exit(main())
