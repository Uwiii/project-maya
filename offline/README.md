# Project Maya: offline build and run on Windows (AMD HIP)

This folder holds everything needed to build and run Project Maya on a Windows PC that never reaches the internet
while it builds or serves.  Every file Maya needs is fetched **once, by hand, on a connected machine**, checked
against a published SHA-256 or commit id, and copied over.  After that, nothing Maya runs can download anything.

It was written for, and tested on:

| | |
|---|---|
| GPU | AMD Radeon RX 9070, 16 GB (gfx1201, RDNA 4) |
| CPU / RAM | Ryzen 7 5800X3D, 96 GB DDR4-3600 (one NUMA node) |
| OS | Windows 11 Pro x64 |
| Toolchain | Visual Studio 2026 Community (C++ workload, C++ CMake tools), Python 3.13, ROCm SDK for Windows (TheRock wheels) |
| Models | Mistral 5 Nano (NemoChonk-Nano-95B-A7B-Preview) GGUF, Qwen3.8-Flash-Next GSQ-RCO IQ3_S GGUF |

Other RDNA 3 / RDNA 4 cards should work by changing `MAYA_ARCHS`; they were not tested.

---

## Contents

1. [What "offline" means here](#1-what-offline-means-here)
2. [Files in this folder](#2-files-in-this-folder)
3. [One-time downloads (on a connected machine)](#3-one-time-downloads-on-a-connected-machine)
4. [Python environment and the local-only guard](#4-python-environment-and-the-local-only-guard)
5. [ROCm SDK](#5-rocm-sdk)
6. [Building the engines](#6-building-the-engines)
7. [Preparing the models](#7-preparing-the-models)
8. [Run configs and starting Maya](#8-run-configs-and-starting-maya)
9. [Memory on Windows: the zero-copy RAM tier](#9-memory-on-windows-the-zero-copy-ram-tier)
10. [Updating to a new Maya release](#10-updating-to-a-new-maya-release)
11. [Troubleshooting](#11-troubleshooting)

---

## 1. What "offline" means here

Maya itself is mostly local, but several of its paths reach out by design: `maya.py --setup` downloads models, ROCm
and Python packages, CMake fetches llama.cpp when no local checkout is given, and the dashboard asks GitHub for new
releases.  The offline build closes each of them:

| Path | How it is closed |
|---|---|
| Python code (maya.py, serve/, tools/) | `maya_local_only.py`, loaded by a `.pth` file before any Maya code, refuses DNS lookups and outgoing connections to anything but loopback, and refuses `curl`, `winget`, git's network commands and `pip install` without `--no-index`. |
| Python packages | Installed from local wheels with `--no-index --require-hashes`. |
| llama.cpp / ggml | Taken from a local checkout through `MAYA_GGML_DIR`, so CMake's `FetchContent` never runs. The build script checks the checkout is at the commit Maya pins. |
| ROCm | Read from an already installed SDK; the build never asks `rocm-sdk` or pip to install anything. |
| Update check | `MAYA_UPDATE_CHECK=0` (set by the guard, by `start-maya.bat` and in the run configs). |
| Browser | `MAYA_NO_OPEN=1`: the dashboard is not opened automatically. |

What stays allowed: serving the OpenAI-compatible API and the dashboard on this PC or the LAN (accepting a
connection is not an outgoing connection).

The engines this build makes (`maya.exe`, `maya-nemochonk.exe`, `maya-vision.exe`) contain no socket code at all;
they talk to `serve/server.py` over pipes.  `maya-ds4` (DeepSeek) does open TCP connections for its multi-PC pool;
it is not built here.

## 2. Files in this folder

| File | Purpose |
|---|---|
| `maya_local_only.py` | The guard: wraps `socket` and `subprocess` in every Python process of `.venv`. Standard library only. |
| `install_local_only.py` | Writes the `.pth` file into `.venv` and checks that the guard works (`--check`, `--remove`). |
| `requirements-offline.txt` | The Python packages Maya needs to serve, pinned with their PyPI SHA-256 (CPython 3.13, win_amd64). |
| `build-maya-hip.bat` | Builds `maya.exe` and `maya-nemochonk.exe` with HIP, no downloads. |
| `build-maya-vision-cpu.bat` | Optional: builds `maya-vision.exe` (CPU) for pictures with Qwen. |
| `start-maya.bat` | Starts Maya with a run config; refuses to start if the guard is not installed. |
| `configs/*.example.json` | Run configs for Mistral 5 Nano and Qwen3.8-Flash-Next, with placeholder paths and key. |

The C++ change for Windows memory use (section 9) lives in the engine source itself
(`src/nemochonk/gpu/nc_gpu_backend.cu`), not in this folder.

## 3. One-time downloads (on a connected machine)

Do these on any machine with internet access, then copy the results to the offline PC.  Verify every item; do not
skip the checks.

### 3.1 This repository

```bat
git clone https://github.com/Uwiii/project-maya.git
cd project-maya
git log -1 --format="%H %ad %s"
```

Note the commit id and review what changed since the last version you trusted (section 10).

### 3.2 llama.cpp at the pinned commit

Maya pins one llama.cpp commit for ggml; it is the first word of `third_party/ggml/VERSION.txt`
(at the time of writing `3cf03257f219afbe7334045ff7c6a06ac68c627d`).  Fetch exactly that commit:

```bat
set PIN=3cf03257f219afbe7334045ff7c6a06ac68c627d
mkdir third_party\llama.cpp
cd third_party\llama.cpp
git init -q
git remote add origin https://github.com/ggml-org/llama.cpp.git
git fetch -q --depth 1 origin %PIN%
git checkout -q FETCH_HEAD
git rev-parse HEAD
```

`git rev-parse HEAD` must print the pinned id.  `third_party/llama.cpp/` is in `.gitignore`; copy the folder with
the repository.  `build-maya-hip.bat` refuses a checkout at any other commit.

### 3.3 Python wheels

The packages and their hashes are in `requirements-offline.txt` (CPython 3.13, Windows x64).  Download them into one
folder; `--require-hashes` makes pip reject any file whose SHA-256 differs from the pinned one:

```bat
py -3.13 -m pip download --only-binary=:all: --platform win_amd64 --python-version 3.13 ^
    --require-hashes -r offline\requirements-offline.txt -d wheels
```

For another Python version, re-pin the versions and take the hashes from each package's PyPI page
(`https://pypi.org/project/<name>/<version>/#files`).

`third_party/wheels/` (Textual and its dependencies, for the setup screen) already ships with the repository.

### 3.4 ROCm SDK for Windows

AMD's ROCm for Windows comes as pip wheels from TheRock.  Maya's own installer uses
`rocm[libraries,devel,device-<arch>]==7.14.1` from `https://repo.amd.com/rocm/whl-multi-arch/` (see
`THEROCK_VERSION` in `maya.py`).  The build in this guide was tested with `10.2.0a20260930` from AMD's nightly index;
either works with the build script, which only needs the SDK root.

```bat
py -3.13 -m pip download --index-url https://repo.amd.com/rocm/whl-multi-arch/ ^
    "rocm[libraries,devel,device-gfx1201]==7.14.1" -d rocm-wheels
```

These wheels are signed by nothing pip checks; download them only from AMD's index, keep the folder read-only after
downloading, and record each file's SHA-256 (`certutil -hashfile <file> SHA256`) so a later copy can be compared.

### 3.5 Model files

Download from Hugging Face in a browser or with `curl`, then compare each file's SHA-256 with the value the
repository page shows (Files and versions, click the file, "SHA256"):

```bat
certutil -hashfile NemoChonk-Nano-95B-A7B-Preview-MXFP4_MOE-00001-of-00002.gguf SHA256
```

Tested files:

| Model | Repository | Files |
|---|---|---|
| Mistral 5 Nano, MXFP4 experts + Q8_0 dense (recommended) | `lmstudio-community/NemoChonk-Nano-95B-A7B-Preview-GGUF` | `...-MXFP4_MOE-00001-of-00002.gguf`, `...-00002-of-00002.gguf` (55.2 GB) |
| Mistral 5 Nano, MXFP4 experts + BF16 dense (lossless) | same | `...-BF16-0000{1,2}-of-00002.gguf` (59.9 GB) |
| Mistral 5 Nano, Maya-M (IQ3_S experts) | `peasantsmith/NemoChonk-Nano-95B-A7B-Preview-Maya-GGUF` | `Maya-M/...-Maya-M-IQ3_S-0000{1,2}-of-00002.gguf` (45.9 GB); hashes also in its `download.json` |
| Qwen3.8-Flash-Next GSQ-RCO IQ3_S | ISTA-DASLab's GSQ-RCO repository | two shards (83.6 GB) and, for pictures, `mmproj-Qwen3.8-Flash-Next-BF16.gguf` |

## 4. Python environment and the local-only guard

On the offline PC, in the repository folder:

```bat
py -3.13 -m venv .venv
.venv\Scripts\python.exe -m pip install --no-index --require-hashes --find-links <path-to>\wheels ^
    -r offline\requirements-offline.txt
.venv\Scripts\python.exe offline\install_local_only.py
```

The last command writes `maya-local-only.pth` into `.venv\Lib\site-packages` and then checks, in a fresh Python
process, that:

* a DNS lookup of `example.com` and a connection to `1.1.1.1` are refused;
* `curl` and `pip install` from an index are refused;
* a connection to `127.0.0.1` still works.

Expected output:

```
wrote ...\.venv\Lib\site-packages\maya-local-only.pth
  -> ...\offline\maya_local_only.py
local-only mode works: lookups, outgoing connections, curl and pip from an index are refused; loopback connections are allowed
```

Run `offline\install_local_only.py --check` at any time to re-check.  The `.pth` holds the absolute path of
`maya_local_only.py`: if the repository moves, run the install again.  Install the guard **before** running any
other Maya command in this environment.

## 5. ROCm SDK

Install the ROCm wheels into a separate virtual environment (it is large, and it keeps Maya's `.venv` small):

```bat
py -3.13 -m venv C:\rocm-venv
C:\rocm-venv\Scripts\python.exe -m pip install --no-index --find-links <path-to>\rocm-wheels ^
    "rocm[libraries,devel,device-gfx1201]==7.14.1"
C:\rocm-venv\Scripts\rocm-sdk.exe init
C:\rocm-venv\Scripts\rocm-sdk.exe path --root
```

The last command prints the SDK root (the folder with `bin\` and `lib\llvm\bin\clang++.exe`), for example
`C:\rocm-venv\Lib\site-packages\_rocm_sdk_devel`.  The build script takes it either directly
(`MAYA_ROCM_ROOT=<root>`) or through the venv (`ROCM_VENV=C:\rocm-venv`).  Run configs need `<root>\bin` in
`lib_dirs`, because the engines load `amdhip64_*.dll`, hipBLAS and the other runtime DLLs from there.

An SDK installed for another program (for example Strata's `.rocm-win`) works the same way: point
`MAYA_ROCM_ROOT` at its `_rocm_sdk_devel` folder.  The build only reads it.

## 6. Building the engines

Requirements: Visual Studio 2022 or 2026 (or Build Tools) with **Desktop development with C++** and
**C++ CMake tools for Windows** (this provides `cmake` and `ninja`).

```bat
set MAYA_ROCM_ROOT=C:\rocm-venv\Lib\site-packages\_rocm_sdk_devel
offline\build-maya-hip.bat
```

What it does:

1. finds Visual Studio with `vswhere`, loads `vcvars64.bat`, finds `ninja`;
2. checks `third_party\llama.cpp` is at the pinned commit;
3. configures `build-hip\` once with the same CMake flags as `maya.py`'s `compile_engine_hip`
   (`-DMAYA_ENABLE_HIP=ON -DMAYA_PREFILL_MMQ=ON -DMAYA_NATIVE_EXPERTS=ON -DMAYA_PORTABLE=ON`,
   `-DCMAKE_HIP_ARCHITECTURES=%MAYA_ARCHS%`, `-DMAYA_GGML_DIR=...`);
4. builds the targets: `maya` and `maya-nemochonk` by default, or the ones given
   (`offline\build-maya-hip.bat maya-nemochonk`).

Settings (environment variables):

| Variable | Default | Meaning |
|---|---|---|
| `MAYA_ROCM_ROOT` | (none) | ROCm SDK root. Required unless `ROCM_VENV` is set. |
| `ROCM_VENV` | (none) | A venv with the ROCm wheels; its `rocm-sdk path --root` is used. |
| `MAYA_ARCHS` | `gfx1201` | GPU architectures, `;`-separated (`gfx1100` for RX 7900, `gfx1200;gfx1201` for all RX 9000). |
| `MAYA_GGML_DIR` | `third_party\llama.cpp` | llama.cpp checkout at the pinned commit. |
| `BUILD_DIR` | `build-hip` | Build folder. Delete it after changing `MAYA_ARCHS` or the ROCm SDK. |
| `MAYA_JOBS` | `8` | Parallel compile jobs. |
| `MAYA_NINJA` | (from PATH) | `ninja.exe`, if Visual Studio's environment does not provide one. |

Output: `build-hip\maya.exe` (about 54 MB) and `build-hip\maya-nemochonk.exe` (about 9 MB).  A full build takes
roughly 20 to 40 minutes on an 8-core CPU; most of it is `maya`.  Compiler warnings are expected; the script ends
with `BUILD OK`.

Pictures with Qwen (optional):

```bat
offline\build-maya-vision-cpu.bat
```

builds `build-vision\bin\maya-vision.exe`, llama.cpp's mtmd for the CPU with Maya's patches.

## 7. Preparing the models

Maya's own setup (`maya.py --setup`) normally downloads and prepares models.  Offline, the same steps are run by
hand on files you already have.  Keep prepared data outside the repository, for example in `C:\maya\data`.

### 7.1 Mistral 5 Nano (NemoChonk-Nano-95B-A7B-Preview)

`maya-nemochonk.exe` reads the GGUF directly, in either Maya's layout or llama.cpp's.  The multi-token-prediction
(MTP) head is inside the file.  Only the tokenizer has to be extracted once:

```bat
.venv\Scripts\python.exe tools\nemochonk_extract_tokenizer.py ^
    D:\models\NemoChonk-Nano-95B-A7B-Preview-GGUF\NemoChonk-Nano-95B-A7B-Preview-MXFP4_MOE-00001-of-00002.gguf ^
    C:\maya\data\nemochonk\tokenizer
copy /y C:\maya\data\nemochonk\tokenizer\chat_template.jinja C:\maya\data\nemochonk\tokenizer\chat_template.from-gguf.jinja
copy /y tools\nemochonk\chat_template.jinja C:\maya\data\nemochonk\tokenizer\chat_template.jinja
```

The second and third lines keep the GGUF's own template for reference and use Maya's tested template
(`tools/nemochonk/chat_template.jinja`), which handles reasoning effort and tool calls the way Maya's server expects.
All NemoChonk GGUFs share one vocabulary, so one tokenizer folder serves every quant.

Pictures: the `mmproj` file published next to llama.cpp-layout GGUFs (`projector_type` `pixtral`) is not accepted by
`maya-nemochonk`, which wants `nemochonk` or `patch_merge`.  Run Mistral 5 Nano text-only, or use Maya's own mmproj.

Which file (measured on the PC in the table above; KL and top-1 against the lossless BF16 file, 9,814 tokens of
Python, C++, Ukrainian text and logs; the engine's own run-to-run noise is KL 0.0012 / top-1 99.1%):

| File | Size | KL mean | Top-1 | Decode (EN / UK) | 26K-token prompt |
|---|---|---|---|---|---|
| BF16 (lossless) | 59.9 GB | reference | reference | 24.9 / 26.2 tok/s | 360 tok/s |
| MXFP4_MOE | 55.2 GB | 0.0019 | 98.8% | 25.8 / 28.5 tok/s | 501 tok/s |
| Maya-M (IQ3_S experts) | 45.9 GB | 0.0150 | 96.3% | 27.8 / 30.9 tok/s | 527 tok/s |

MXFP4_MOE keeps the original MXFP4 experts and only quantizes the dense layers to Q8_0: its loss is at the noise
level, and its smaller dense part leaves room for about 1.8 times as many experts in VRAM.  Maya-M saves RAM at a
measurable cost, mostly on non-English text (Ukrainian: KL 0.028, top-1 93.1%).

### 7.2 Qwen3.8-Flash-Next (GSQ-RCO IQ3_S)

`maya.exe` reads the experts from the GGUF and the rest from a small pack (dense weights, tokenizer, index) that is
built once from the same GGUF:

```bat
set GGUF1=D:\models\Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S\Qwen3.8-Flash-Next-GSQ-RCO-IQ3_S-00001-of-00002.gguf
.venv\Scripts\python.exe tools\iq_pack.py --gguf %GGUF1% --out C:\maya\data\packs\qwen-iq3_s --compat-bf16
```

`iq_pack.py` takes under a minute and writes about 1.5 GB (`dense.bin`, `index.txt`, `native_experts.txt`,
`tokenizer\`).

**The drafting (MTP) head.**  The GSQ-RCO GGUF carries no NextN block (`tools\mtp_from_gguf.py` only works for GGUFs
that do, and refuses this one), so the head is built from the 31 `mtp.*` tensors of Qwen's BF16 checkpoint.

1. On the connected machine, fetch only those tensors (about 2.9 GB of HTTP range reads out of the 360 GB
   checkpoint).  Use a Python **outside** Maya's guarded `.venv`; the script needs only the standard library:

   ```bat
   py -3.13 tools\mtp_fetch.py inventory --out mtp-src
   py -3.13 tools\mtp_fetch.py fetch --out mtp-src
   ```

   `mtp-src\mtp-manifest.json` records each tensor's source shard, byte range and SHA-256.  Byte ranges cannot be
   checked against the shards' published hashes, so keep the manifest with the files and compare it when you fetch
   again.  The script reads Qwen's `main` branch (Qwen replaced the MTP weights on 2026-12-07).

2. On the offline PC, pack the head and write the engine's runtime files:

   ```bat
   .venv\Scripts\python.exe tools\mtp_pack.py --src <path-to>\mtp-src --experts q2_0 --out C:\maya\data\mtp-q2_0.gguf
   .venv\Scripts\python.exe tools\mtp_rt.py --gguf C:\maya\data\mtp-q2_0.gguf --out C:\maya\data\packs\qwen-iq3_s\mtp
   ```

   `mtp_pack.py` takes a few minutes; `mtp_rt.py` a few seconds.  The runtime folder holds `experts.bin`,
   `dense.bin` and `dense.txt`, about 0.8 GB.

If Strata is installed on the same PC, its runtime folder (`Strata-data\mtp\rt`) has the same format and can be
copied to `<pack>\mtp` instead; built from the same tensors, the two are byte-for-byte identical.

Optional:

* `--expert-profile <file>`: a ranking of the most used experts, so the hottest ones start in VRAM.  Without it the
  engine learns as it runs.
* `tools\draft_vocab.py` builds a draft-vocabulary subset (`<pack>\mtp\draft_vocab.bin`) that speeds up drafting for
  a given script; see its `--help`.

## 8. Run configs and starting Maya

A run config is the JSON file `maya.py --config` reads.  Start from `offline\configs\*.example.json` and change:

| Key | Meaning |
|---|---|
| `exe` | The engine: `build-hip\maya-nemochonk.exe` for Mistral 5 Nano, `build-hip\maya.exe` for Qwen. |
| `args` | Engine arguments: model files, context, KV cache, drafting. |
| `tokenizer`, `chat_template` | The folders prepared in section 7. |
| `lib_dirs` | `<ROCm SDK root>\bin`. |
| `host`, `port` | `127.0.0.1` for this PC only, `0.0.0.0` for the LAN. |
| `api_key` | The Bearer key clients must send. Set your own; never leave `change-me` on a LAN-facing server. |
| `sampling`, `reasoning_effort` | Defaults when a request does not set them. |
| `env` | Environment for the engine. Keep `MAYA_UPDATE_CHECK=0` and `MAYA_NO_OPEN=1`. |
| `log` | The engine's log file. |
| `installer` | What `maya.py --setup` would have recorded; informational for a hand-written config. |

Start:

```bat
offline\start-maya.bat C:\maya\configs\nemochonk-mxfp4-hip.json
```

`start-maya.bat` refuses to start when the guard is not installed in `.venv`.  When the model is loaded, the server
prints its address.  Check it from another console:

```bat
curl -s -H "Authorization: Bearer <your key>" http://127.0.0.1:8080/v1/models
```

(`curl` is refused only inside Maya's Python, not in your own console.)

Clients use the OpenAI-compatible API at `http://<host>:<port>/v1` (`/v1/chat/completions`, `/v1/responses`,
`/v1/messages`).  For the LAN, allow the port in Windows Firewall, for the Private profile only:

```powershell
New-NetFirewallRule -DisplayName "Maya 8080" -Direction Inbound -Protocol TCP -LocalPort 8080 -Action Allow -Profile Private
```

Run one engine at a time: each takes most of the VRAM and RAM, and the port.

## 9. Memory on Windows: the zero-copy RAM tier

When a model does not fit in VRAM, `maya-nemochonk` keeps the remaining experts in RAM and runs them on the CPU.
Upstream does this by copying those experts out of the memory-mapped GGUF into private heap memory.  On Windows that
costs twice:

* the copy is private memory, charged to the **commit limit** (RAM + page file): about 40 GiB for Mistral 5 Nano
  MXFP4 on a 16 GB card;
* the GGUF stays mapped anyway (the token embeddings are read from it), and the pages the copy read stay in the
  engine's working set, so Windows reports almost no available RAM.

The fix in `src/nemochonk/gpu/nc_gpu_backend.cu` makes the RAM tier read the experts **in place from the mapped
file** when there is one NUMA node (on Linux, and with several NUMA nodes, nothing changes):

* an expert's RAM slot is its own position in the GGUF tensor, so no bytes are copied and nothing is written to the
  read-only mapping;
* the experts' pages are faulted in at load, as the copy did, so the first tokens do not wait for the drive;
* when the optional hot-expert promotion swaps an expert from VRAM back to RAM, nothing is copied back: its bytes are
  already in the file.

`MAYA_NC_RAM_ZERO_COPY=0` restores the copy; `=1` forces zero-copy on other platforms.

Measured with the same engine build, Mistral 5 Nano MXFP4_MOE, 262K context, the PC from the top of this page
(experts: 1,934 in VRAM, 12,402 in RAM in all three runs):

| | Copy (`MAYA_NC_RAM_ZERO_COPY=0`) | Zero-copy (default on Windows) | Zero-copy + `MAYA_NC_EXP_PROMOTE=1` |
|---|---|---|---|
| System commit after load | 76.3 GiB | **36.1 GiB** | 36 to 40 GiB |
| Engine private memory | 40.8 GiB | **0.7 GiB** | 3.3 GiB |
| Available RAM after load | 0.7 GiB | **29.3 GiB** | 27.8 GiB |
| Decode, English (tok/s) | 32.5 / 39.6 | 40.0 / 39.8 | **47.0** |
| Decode, Ukrainian (tok/s) | 34.2 | 36.6 | **46.4** |
| 26K-token prompt (tok/s) | 686 / 737 | 717 / 749 | **863** |

(Two numbers: first and second pass.  Short greedy answers were identical between copy and zero-copy; answers to
long prompts differ after a few dozen characters, as they do between two runs of the same mode.)

Hot-expert promotion (`MAYA_NC_EXP_PROMOTE=1`) moves the most used experts into VRAM while the model runs.  Upstream
keeps it off when experts run on the CPU, because swaps can stall a prompt and make greedy output differ between
repeats.  With zero-copy a swap no longer copies the evicted expert back to RAM, so it is cheaper; in the run above it
gave +15 to 25% decode and +15% prompt speed.  Turn it on per run config (`"env": {"MAYA_NC_EXP_PROMOTE": "1"}`) if
repeatable output does not matter to you.

Trade-off of zero-copy: the RAM experts are file-backed pages.  Under heavy memory pressure Windows may drop some of
them, and the next token that needs them reads them from the drive again (slower for a moment, never wrong).  The
copy cannot be dropped, but it can push the whole PC into the commit limit, which is worse.

## 10. Updating to a new Maya release

1. On the connected machine, fetch the new release into the fork (`git fetch upstream --tags`, then merge or rebase
   this branch onto the release tag).  Upstream is `https://github.com/mw00/project-maya`.
2. Review what changed before building.  At minimum, search the added lines for new network and process code:

   ```bash
   git diff <old>..<new> -U0 | grep '^+' > added.txt
   grep -n -E 'urllib|requests\.|http\.client|socket\.|subprocess|Popen|os\.system|curl|wget|winget|FetchContent|ExternalProject|file\(DOWNLOAD|WinHttp|InternetOpen|URLDownload|getaddrinfo|https?://' added.txt
   grep -n -i -E 'winreg|reg add|schtasks|Add-MpPreference|netsh|eval\(|exec\(|b64decode|marshal\.loads|rmtree|remove_all' added.txt
   git diff --numstat <old>..<new> | awk '$1=="-"'          # new binary files
   ```

   and read every hit.  Also check `third_party/ggml/VERSION.txt`: a new llama.cpp pin needs a new checkout (3.2).
3. Copy the repository to the offline PC, keep `.venv` and `third_party\llama.cpp` (or replace them as needed),
   run `offline\install_local_only.py --check`, delete `build-hip\` and rebuild.
4. Keep the previous `build-hip\` (renamed) until the new build has served a few requests.

## 11. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `local-only mode: Maya does not reach ...` in a log | The guard refused a download. Expected; provide the file locally instead. |
| `start-maya.bat`: local-only mode is not installed | Run `.venv\Scripts\python.exe offline\install_local_only.py`. |
| Build: `llama.cpp is at ..., Maya pins ...` | The checkout is at another commit; redo 3.2 with the pinned id. |
| Build: `No ROCm compiler in ...` | `MAYA_ROCM_ROOT` must be the folder that holds `lib\llvm\bin\clang++.exe`. |
| Build: `ninja.exe was not found` | Install "C++ CMake tools for Windows" in the Visual Studio Installer, or set `MAYA_NINJA`. |
| Engine exits at start, `amdhip64_*.dll` not found | `lib_dirs` in the run config must contain `<ROCm SDK root>\bin`. |
| `--mmproj could not be loaded` with NemoChonk | llama.cpp's `pixtral` mmproj is not supported by `maya-nemochonk`; remove `--mmproj`. |
| Clients on the LAN cannot connect | `host` must be `0.0.0.0`; allow the port in Windows Firewall (section 8); set the network to Private. |
| The PC slows down or programs crash while Maya runs | Windows commit limit (RAM + page file) is exhausted; see section 9, and run one engine at a time. |
