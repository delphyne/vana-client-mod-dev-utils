# vana-client-mod-dev-utils: tools for writing vana-client mods (a full-window screenshot, an FPS counter, an event log).
#
#   make install      check the mod, then link this folder into vana-client's mods folder as "mod-dev-utils"
#   make uninstall    remove that link
#   make audiotest-sounds  write the tones /audiotest plays into sounds/audiotest (git-ignored)
#   make check        Lua syntax (with luac, if installed) and mod.toml's rules (tools/check.py)
#
# A LandSandBoat server on this machine, for playing any cutscene with GM commands (README, "A local server"):
#   make lsb-up       clone LSB, build its image, load the meshes (each only the first time), start the server
#   make lsb-down     stop it; the database (accounts, characters) is kept
#   make gm NAME=...  make that character a GM, so the server's ! commands work (LEVEL=0 takes it back)
#   make lsb-play     start the server, then vana-client logged in to it as a GM character made for this, from a
#                     throwaway profile (CHAR=Name for another character; FRESH=1 takes your settings again)
#   make lsb-client   only make that profile, account and character
#   make lsb-ps, lsb-logs [S=map], lsb-pull, lsb-build, lsb-wipe: see `make help`
#   make catalogue    list LSB's events (by mission and quest line, and by zone) in data/catalogue.lua
#
# The Python tools use the standard library only: no virtualenv or packages, just python3 (3.11 or newer for the
# manifest check).
#
# MODS_DIR overrides where the client keeps its mods; MOD_NAME the link's name (/lua load mod-dev-utils).

MOD_NAME ?= mod-dev-utils
PYTHON ?= python3
LUAC ?= luac
LUA ?= lua

# vana-client's data folder (dirs::data_dir): macOS ~/Library/Application Support, Linux $XDG_DATA_HOME or
# ~/.local/share; its mods are in vana-client/mods there.
UNAME := $(shell uname -s)
ifeq ($(UNAME),Darwin)
  DATA_DIR := $(HOME)/Library/Application Support
else
  DATA_DIR := $(if $(XDG_DATA_HOME),$(XDG_DATA_HOME),$(HOME)/.local/share)
endif
MODS_DIR ?= $(DATA_DIR)/vana-client/mods
LINK = $(MODS_DIR)/$(MOD_NAME)

# The local server. LSB_DIR is a full clone of LandSandBoat, kept outside this folder (the client links this folder
# as the mod, so it stays small); phase 2's catalogue reads its scripts too.
LSB_DIR ?= $(HOME)/.cache/vana-cutscenes/lsb
LSB_REPO ?= https://github.com/LandSandBoat/server
LSB_IMAGE = vana-lsb/server:local
MESH_IMAGE ?= ghcr.io/landsandboat/ximeshes:latest
# Generated server modules (tools/lsb-blanks.py), mounted by the compose file.
LSB_MODULES ?= $(HOME)/.cache/vana-cutscenes/modules
# Docker, or Podman where there is no docker (Bazzite and other Fedora Atomic desktops ship Podman only). Podman's
# `compose` runs a compose provider (docker-compose, e.g. from Homebrew) against Podman's socket.
DOCKER ?= $(shell command -v docker >/dev/null 2>&1 && echo docker || { command -v podman >/dev/null 2>&1 && echo podman || echo docker; })
export DOCKER
COMPOSE = LSB_MODULES="$(LSB_MODULES)" $(DOCKER) compose -f docker/compose.yml
SQL = $(COMPOSE) exec -T database mariadb -uxiadmin -ppassword xidb
LEVEL ?= 5
# The throwaway client profile for the local server (tools/lsb-client.py): CLIENT_DIR holds it, CLIENT_BIN is the
# client it starts (on macOS the app bundle's, if `make app` in the workspace built one).
CLIENT_DIR ?= $(HOME)/.cache/vana-cutscenes/client
CLIENT_REPO ?= $(CURDIR)/../vana-client
CLIENT_BIN ?= $(firstword $(wildcard $(CLIENT_REPO)/target/release/vana-client.app/Contents/MacOS/vana-client) \
                $(CLIENT_REPO)/target/release/vana-client)
CHAR ?= Cutscene
LSB_CLIENT = $(PYTHON) -I tools/lsb-client.py --dir "$(CLIENT_DIR)" --bin "$(CLIENT_BIN)" --cwd "$(CLIENT_REPO)" \
             --char "$(CHAR)" --level $(LEVEL) $(if $(CLIENT_CONFIG),--config "$(CLIENT_CONFIG)") $(if $(FRESH),--fresh) \
             $(foreach k,race face size job nation,$(if $($(k)),--$(k) $($(k))))

.DEFAULT_GOAL := help
.PHONY: help install uninstall check check-python catalogue audiotest-sounds \
        lsb-up lsb-down lsb-ps lsb-logs lsb-pull lsb-build lsb-wipe lsb-docker lsb-clone lsb-image lsb-meshes gm lsb-play lsb-client lsb-blanks

help:
	@echo "make install     check the mod, then link it into $(MODS_DIR) as '$(MOD_NAME)'"
	@echo "make uninstall   remove that link"
	@echo "make check       Lua syntax and mod.toml's rules"
	@echo "make audiotest-sounds  the tones /audiotest plays (sounds/audiotest, git-ignored)"
	@echo
	@echo "A LandSandBoat server on this machine (Docker), for playing cutscenes with GM commands:"
	@echo "make lsb-up      clone LSB into $(LSB_DIR), build its image, load the meshes"
	@echo "                 (each only the first time; the build takes a while), then start the server on 127.0.0.1"
	@echo "make lsb-down    stop the server; accounts and characters are kept"
	@echo "make gm NAME=... make that character a GM (LEVEL=0 takes it back); log the character in again after"
	@echo "make lsb-play    start the server and vana-client, logged in as the GM character $(CHAR) (made the first time)"
	@echo "                 from a throwaway profile in $(CLIENT_DIR): none of it reaches your"
	@echo "                 own settings. CHAR=Name for another character; FRESH=1 copies your settings into it again"
	@echo "make lsb-client  only make that profile, account and character"
	@echo "make lsb-ps      what is running          make lsb-logs [S=map]   follow the logs (of one service)"
	@echo "make lsb-pull    move the clone to LSB's newest commit, then: make lsb-build, make lsb-up"
	@echo "make lsb-build   build the image again    make lsb-wipe CONFIRM=1 delete the database and the profile"
	@echo "make catalogue   read the clone's scripts and write data/catalogue.lua: the events of each mission and"
	@echo "                 quest line and of each zone, with the parameters they are started with (no Docker needed)"

check-python:
	@command -v $(PYTHON) >/dev/null || { echo "$(PYTHON) not found: install Python 3.11 or newer" >&2; exit 1; }
	@$(PYTHON) -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else "Python 3.11 or newer is needed (tomllib); found " + sys.version.split()[0])'

check: check-python
	@if command -v $(LUAC) >/dev/null; then \
	  $(LUAC) -p init.lua cutscenes.lua audiotest.lua claude.lua && echo "init.lua, cutscenes.lua, audiotest.lua, claude.lua: Lua syntax ok" && tools/check-globals.sh $(LUAC); \
	else \
	  echo "init.lua: $(LUAC) not found, Lua syntax not checked (Homebrew: brew install lua)"; \
	fi
	@$(PYTHON) -I tools/check.py mod.toml
	@$(PYTHON) -I -c 'import ast, sys; [ast.parse(open(f).read(), f) for f in sys.argv[1:]]' tools/lsb-client.py tools/lsb-blanks.py && echo "tools/lsb-client.py, lsb-blanks.py: Python syntax ok"
	@$(PYTHON) -I -m unittest discover -s tools/tests
	@if command -v $(LUA) >/dev/null; then $(LUA) tools/tests/cutscenes_test.lua && $(LUA) tools/tests/claude_test.lua; \
	else echo "cutscenes.lua, claude.lua: $(LUA) not found, their tests not run"; fi
	@if [ -f data/catalogue.lua ] && command -v $(LUAC) >/dev/null; then \
	  $(LUAC) -p data/catalogue.lua && echo "data/catalogue.lua: Lua syntax ok"; \
	fi

# A link, not a copy: `git pull` here updates the mod, and /lua reload $(MOD_NAME) loads it. An existing link is
# repointed; anything else under that name is left alone.
# The tones /audiotest plays (sounds/audiotest, git-ignored).
audiotest-sounds:
	@$(PYTHON) -I tools/audiotest-sounds.py

install: check
	@mkdir -p "$(MODS_DIR)"
	@if [ -L "$(LINK)" ]; then \
	  ln -sfn "$(CURDIR)" "$(LINK)" && echo "relinked $(LINK) -> $(CURDIR)"; \
	elif [ -e "$(LINK)" ]; then \
	  echo "$(LINK) exists and is not a link: move it away first, or install under another name: make install MOD_NAME=..." >&2; exit 1; \
	else \
	  ln -s "$(CURDIR)" "$(LINK)" && echo "linked $(LINK) -> $(CURDIR)"; \
	fi
	@echo "In the client: Config > Settings > Mods, switch on Mod Dev Utils, then /lua load $(MOD_NAME) (or log in again)."

uninstall:
	@if [ -L "$(LINK)" ] && [ "$$(readlink "$(LINK)")" = "$(CURDIR)" ]; then \
	  rm "$(LINK)" && echo "removed $(LINK)"; \
	elif [ -e "$(LINK)" ] || [ -L "$(LINK)" ]; then \
	  echo "$(LINK) is not a link to this folder; left alone" >&2; exit 1; \
	else \
	  echo "$(LINK) is not installed"; \
	fi

# --- A local LandSandBoat server ---------------------------------------------------------------------------------

lsb-docker:
	@command -v $(DOCKER) >/dev/null || { echo "neither docker nor podman found: install Docker Desktop (or another Docker with compose)" >&2; exit 1; }
	@$(DOCKER) info >/dev/null 2>&1 || { echo "$(DOCKER) is not running: start it, then run this again" >&2; exit 1; }
	@$(DOCKER) compose version >/dev/null 2>&1 || { echo "$(DOCKER) compose does not work: install docker-compose (brew install docker-compose)" >&2; exit 1; }

# One commit deep: the build and dbtool need a git repo, not its history.
lsb-clone:
	@if [ -d "$(LSB_DIR)/.git" ]; then :; else \
	  mkdir -p "$(dir $(LSB_DIR))" && git clone --depth 1 "$(LSB_REPO)" "$(LSB_DIR)"; \
	fi

lsb-pull: lsb-clone
	@if [ -n "$$(git -C "$(LSB_DIR)" status --porcelain)" ]; then \
	  echo "$(LSB_DIR) has changes of its own; left alone" >&2; exit 1; \
	fi
	git -C "$(LSB_DIR)" pull --depth 1 --ff-only
	@echo "Now: make lsb-build, then make lsb-up (the database is brought up to the new image as it starts)."

# REPO_URL and COMMIT_SHA give the image the git stub dbtool asks for.
lsb-build: lsb-docker lsb-clone
	$(DOCKER) build -f "$(LSB_DIR)/docker/ubuntu.Dockerfile" --tag $(LSB_IMAGE) \
	  --build-arg REPO_URL="$(LSB_REPO)" --build-arg COMMIT_SHA="$$(git -C "$(LSB_DIR)" rev-parse HEAD)" "$(LSB_DIR)"

lsb-image: lsb-docker lsb-clone
	@$(DOCKER) image inspect $(LSB_IMAGE) >/dev/null 2>&1 || $(MAKE) lsb-build

# The map server does not start without both mesh folders. LSB publishes them as an image (amd64 only; it just
# copies files) that fills the two volumes.
lsb-meshes: lsb-docker
	@for v in vana-lsb_navmeshes vana-lsb_ximeshes; do \
	  $(DOCKER) volume inspect $$v >/dev/null 2>&1 || $(DOCKER) volume create $$v >/dev/null || exit 1; \
	done
	@if $(DOCKER) run --rm -v vana-lsb_navmeshes:/n -v vana-lsb_ximeshes:/x --entrypoint sh $(LSB_IMAGE) \
	     -c 'test -n "$$(ls /n)" && test -n "$$(ls /x)"'; then :; else \
	  echo "loading the meshes from $(MESH_IMAGE)" && \
	  $(DOCKER) run --rm --platform linux/amd64 -v vana-lsb_navmeshes:/navmeshes -v vana-lsb_ximeshes:/ximeshes $(MESH_IMAGE); \
	fi

# Blank NPCs for the entities the retail files name and LSB's data lacks, as a module the server loads when it
# starts; made again each time, from the game folder of the client's config (GAME=<.../FINAL FANTASY XI> for another).
lsb-blanks: check-python lsb-clone
	@$(PYTHON) -I tools/lsb-blanks.py --lsb "$(LSB_DIR)" --out "$(LSB_MODULES)" \
	  $(if $(GAME),--game "$(GAME)") $(if $(CLIENT_CONFIG),--config "$(CLIENT_CONFIG)")

# The scenes for the cutscene browser, read from the clone's scripts (nothing of LSB's is run). The file is
# git-ignored: make it again after make lsb-pull.
# The catalogue, then (when vana-client-spoken is beside this repo and the game's files are found) which start
# values change what each scene says, read from the game's event files by its tools/event_options.py, and the
# catalogue again with those as the options the browser asks about. Without that repo the catalogue has no such
# options, and says nothing of it.
SPOKEN ?= $(abspath ../vana-client-spoken)
catalogue: check-python lsb-clone
	@$(PYTHON) -I tools/catalogue.py --lsb "$(LSB_DIR)" --out data/catalogue.lua --overrides scene-overrides.json \
		--computed data/computed-scenes.txt
	@if [ -f "$(SPOKEN)/tools/event_options.py" ]; then \
	  if $(PYTHON) -I "$(SPOKEN)/tools/event_options.py" --file data/computed-scenes.txt --map \
	      > data/event-options.json.tmp 2> data/event-options.log; then \
	    mv data/event-options.json.tmp data/event-options.json; tail -1 data/event-options.log; \
	    $(PYTHON) -I tools/catalogue.py --lsb "$(LSB_DIR)" --out data/catalogue.lua --overrides scene-overrides.json \
	      --options data/event-options.json | grep "ask which option" || true; \
	  else \
	    rm -f data/event-options.json.tmp; echo "the scenes' options were not read (data/event-options.log says why)"; \
	  fi; \
	fi

# The map server reads the module only when it starts, and `up` leaves a running one alone. So the module's digest
# is kept beside it once a map server has started on it ($(LSB_MODULES)/.loaded), and a running map server whose
# module has changed since (the game's files or LSB's data moved on) is started again. That drops a logged-in
# client's session, so with a client running it is only said.
MODULE_SUM = find "$(LSB_MODULES)/blanks" "$(LSB_MODULES)/init.txt" -type f -exec shasum {} + | sort -k2 | shasum | cut -d' ' -f1
lsb-up: lsb-image lsb-meshes lsb-blanks
	@sum=$$($(MODULE_SUM)); \
	 if [ -n "$$($(COMPOSE) ps --quiet --status running map 2>/dev/null)" ] && \
	    [ "$$sum" != "$$(cat "$(LSB_MODULES)/.loaded" 2>/dev/null)" ]; then \
	   if pgrep -x vana-client >/dev/null; then \
	     echo "The NPC module has changed since the map server started, and events may play on the wrong NPCs." >&2; \
	     echo "Close vana-client and run make lsb-up again to start the map server on the new one." >&2; \
	     exit 0; \
	   fi; \
	   echo "the NPC module has changed since the map server started: starting it again"; \
	   $(COMPOSE) restart map || exit 1; \
	   n=0; until $(COMPOSE) logs --since 20s map 2>/dev/null | grep -q "map-server is ready to work"; do \
	     n=$$((n + 1)); \
	     if [ $$n -gt 45 ]; then \
	       echo "The map server has not come up on the new module (make lsb-logs S=map says why)." >&2; exit 1; \
	     fi; \
	     sleep 2; \
	   done; \
	 fi; \
	 $(COMPOSE) up --detach --wait && echo "$$sum" > "$(LSB_MODULES)/.loaded"
	@echo
	@echo "The server is up on 127.0.0.1. make lsb-play starts the client logged in to it; make lsb-down stops it."

lsb-down: lsb-docker
	$(COMPOSE) down

lsb-ps: lsb-docker
	@$(COMPOSE) ps --all

lsb-logs: lsb-docker
	$(COMPOSE) logs --follow --tail 100 $(S)

lsb-wipe: lsb-docker
	@[ "$(CONFIRM)" = 1 ] || { echo "This deletes the local server's accounts, characters and certificate, and the client profile in $(CLIENT_DIR). To do it: make lsb-wipe CONFIRM=1" >&2; exit 1; }
	$(COMPOSE) down --volumes
	rm -rf "$(CLIENT_DIR)"

# The server reads a character's GM level when the character logs in.
gm: lsb-docker
	@case "$(NAME)" in ""|*[!A-Za-z]*) echo "usage: make gm NAME=<character name> [LEVEL=0..5]" >&2; exit 1;; esac
	@case "$(LEVEL)" in [0-5]) ;; *) echo "LEVEL is 0 (no GM) to 5" >&2; exit 1;; esac
	@n=$$($(SQL) -N -e "UPDATE chars SET gmlevel = $(LEVEL) WHERE charname = '$(NAME)'; SELECT ROW_COUNT();") || exit 1; \
	 found=$$($(SQL) -N -e "SELECT COUNT(*) FROM chars WHERE charname = '$(NAME)';"); \
	 if [ "$$found" = 1 ]; then echo "$(NAME): GM level $(LEVEL) (changed: $$n). Log the character out and in again."; \
	 else echo "no character named $(NAME) on the local server; it has: $$($(SQL) -N -e 'SELECT charname FROM chars;' | tr '\n' ' ')" >&2; exit 1; fi

# The account, the character and the profile folder are made if missing; the character is made a GM every time,
# and the profile has this mod linked, switched on and given the actions permission (//cs says the GM commands).
lsb-client: check-python install lsb-up
	@$(LSB_CLIENT) setup

# Blocks until the game closes. The client is not built here: build it in the workspace (make build, or make app).
lsb-play: check-python install catalogue lsb-up
	@$(LSB_CLIENT) play
