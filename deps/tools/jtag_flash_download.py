#!/usr/bin/env python3
"""
Alkaid SoC JTAG-to-Flash Program Downloader (Simulation & Real Hardware Unified).

Workflow (identical for Verilator simulation and real FPGA/ASIC hardware):
  1. Start OpenOCD (simulation: `make jtag_sim` + `make jtag_openocd`;
     real hardware: `openocd -f <your_probe_and_target.cfg>`).
  2. Run this script with your target ELF/BIN and OpenOCD Tcl RPC port (default 6666):
       ./deps/tools/jtag_flash_download.py --elf app.elf --host 127.0.0.1 --port 6666
       ./deps/tools/jtag_flash_download.py --bin app_alkb.bin --port 6666

Backends:
  - openocd-rpc (default): connects to an ALREADY-RUNNING OpenOCD Tcl RPC server
    (host:6666), sources alkaid_flash_download.tcl, and downloads via BootROM tail
    (0x0001_0F80) + DTCM mailbox (0x0900_3F00). Works identically on simulation & hardware.
  - openocd-cli: launches OpenOCD one-shot with alkaid_openocd.cfg + alkaid_flash_download.tcl.
  - rbb: direct Python JTAG client over Verilator remote_bitbang TCP (default port 9824),
    requiring zero OpenOCD installation (useful for simulation / CI).
"""

import argparse
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import List, Optional, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
sys.path.insert(0, str(SCRIPT_DIR))

from pack_qspi_image import build_alkb_image, parse_elf_load_segments  # noqa: E402

# BootROM tail download mode constants
BOOTROM_DL_ENTRY = 0x00010F80
DL_MBOX_BASE = 0x09003F00
DL_MBOX_MAGIC = 0x444C4D42
TOHOST_ADDR = 0x80004080

# DMI register addresses (RISC-V Debug Spec v0.13.2)
DM_DATA0 = 0x04
DM_DMCONTROL = 0x10
DM_DMSTATUS = 0x11
DM_ABSTRACTCS = 0x16
DM_COMMAND = 0x17
DM_SBCS = 0x38
DM_SBADDRESS0 = 0x39
DM_SBDATA0 = 0x3C

# JTAG IR codes (5-bit)
IR_IDCODE = 0x01
IR_DTMCS = 0x10
IR_DMI = 0x11


def load_soc_flash_conf(repo_root: Path) -> Tuple[int, int]:
    """Read SOC_FLASH_APP_OFFSET and SOC_FLASH_APP_SIZE from make.conf."""
    offset = 0x00E00000
    size = 0x00200000
    conf_path = repo_root / "make.conf"
    if conf_path.is_file():
        for raw_line in conf_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = raw_line.split("#", 1)[0].strip()
            if not line or "=" not in line:
                continue
            for key, is_off in (("SOC_FLASH_APP_OFFSET", True), ("SOC_FLASH_APP_SIZE", False)):
                if line.startswith(key):
                    val_str = line.split("=", 1)[1].strip()
                    try:
                        val = int(val_str, 0)
                        if is_off:
                            offset = val
                        else:
                            size = val
                    except ValueError:
                        pass
    return offset, size


def validate_flash_range(flash_addr: int, data_len: int, app_offset: int, app_size: int, allow_unsafe: bool) -> None:
    erase_len = ((data_len + 4095) // 4096) * 4096
    if erase_len == 0:
        erase_len = 4096
    app_end = app_offset + app_size
    if not allow_unsafe:
        if flash_addr < app_offset or (flash_addr + erase_len) > app_end:
            raise RuntimeError(
                f"Refusing to write Flash [0x{flash_addr:06x}, 0x{flash_addr + erase_len:06x}): "
                f"outside SoC Flash partition [0x{app_offset:06x}, 0x{app_end:06x}) "
                f"(front region is reserved for FPGA bitstream; pass --allow-unsafe-flash-range to override)."
            )


class OpenOcdTclRpcClient:
    """Client for OpenOCD's built-in Tcl RPC server (0x1a-delimited TCP, default port 6666)."""

    DELIM = b"\x1a"

    def __init__(self, host: str, port: int, timeout: float = 120.0) -> None:
        self.host = host
        self.port = port
        try:
            self.sock = socket.create_connection((host, port), timeout=timeout)
        except OSError as exc:
            raise RuntimeError(
                f"Cannot connect to OpenOCD Tcl RPC at {host}:{port} ({exc}). "
                f"Make sure OpenOCD is running with `tcl_port {port}`."
            ) from exc

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass

    def run(self, tcl_cmd: str) -> str:
        payload = tcl_cmd.encode("utf-8") + self.DELIM
        self.sock.sendall(payload)
        buf = bytearray()
        while True:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("OpenOCD Tcl RPC connection closed unexpectedly")
            idx = chunk.find(self.DELIM)
            if idx != -1:
                buf.extend(chunk[:idx])
                break
            buf.extend(chunk)
        return buf.decode("utf-8", errors="replace").strip()


class RbbJtagClient:
    """Pure-Python JTAG/DM v0.13.2 client over OpenOCD remote_bitbang TCP."""

    def __init__(self, host: str, port: int, timeout: float = 10.0) -> None:
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.cur_ir = 0xFF

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass

    def _recv_exact(self, n: int) -> bytes:
        buf = bytearray()
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise RuntimeError("remote_bitbang connection closed unexpectedly")
            buf.extend(chunk)
        return bytes(buf)

    def _run_seq(self, tms_tdi_pairs: List[Tuple[int, int]], read_mask: Optional[List[bool]] = None) -> List[int]:
        out = bytearray()
        num_reads = 0
        for idx, (tms, tdi) in enumerate(tms_tdi_pairs):
            low = 0x30 | ((tms & 1) << 1) | (tdi & 1)
            high = 0x34 | ((tms & 1) << 1) | (tdi & 1)
            out.append(low)
            if read_mask is not None and read_mask[idx]:
                out.append(ord("R"))
                num_reads += 1
            out.append(high)
        self.sock.sendall(bytes(out))
        if num_reads == 0:
            return []
        resp = self._recv_exact(num_reads)
        return [1 if b == ord("1") else 0 for b in resp]

    def reset_tap(self) -> None:
        self.sock.sendall(b"r")
        seq = [(1, 0)] * 6 + [(0, 0)]
        self._run_seq(seq)
        self.cur_ir = IR_IDCODE

    def write_ir(self, ir: int) -> None:
        if self.cur_ir == ir:
            return
        seq = [(1, 0), (1, 0), (0, 0), (0, 0)]
        for i in range(5):
            seq.append((1 if i == 4 else 0, (ir >> i) & 1))
        seq.extend([(1, 0), (0, 0)])
        self._run_seq(seq)
        self.cur_ir = ir

    def scan_dr(self, width: int, wdata: int) -> int:
        seq: List[Tuple[int, int]] = [(1, 0), (0, 0), (0, 0)]
        rmask: List[bool] = [False, False, False]
        for i in range(width):
            seq.append((1 if i == width - 1 else 0, (wdata >> i) & 1))
            rmask.append(True)
        seq.extend([(1, 0), (0, 0), (0, 0)])
        rmask.extend([False, False, False])
        bits = self._run_seq(seq, rmask)
        val = 0
        for i, b in enumerate(bits):
            val |= b << i
        return val

    def read_idcode(self) -> int:
        self.write_ir(IR_IDCODE)
        return self.scan_dr(32, 0)

    def dmi_write(self, addr: int, data: int) -> None:
        self.write_ir(IR_DMI)
        req = ((addr & 0x7F) << 34) | ((data & 0xFFFFFFFF) << 2) | 2
        self.scan_dr(41, req)
        rsp = self.scan_dr(41, 0)
        if (rsp & 3) != 0:
            raise RuntimeError(f"dmi_write(0x{addr:02x}, 0x{data:08x}) failed: op={rsp & 3}")

    def dmi_read(self, addr: int) -> int:
        self.write_ir(IR_DMI)
        req = ((addr & 0x7F) << 34) | 1
        self.scan_dr(41, req)
        rsp = self.scan_dr(41, 0)
        if (rsp & 3) != 0:
            raise RuntimeError(f"dmi_read(0x{addr:02x}) failed: op={rsp & 3}")
        return (rsp >> 2) & 0xFFFFFFFF

    def dm_halt(self) -> None:
        self.dmi_write(DM_DMCONTROL, (1 << 31) | 1)
        for _ in range(200):
            if (self.dmi_read(DM_DMSTATUS) & (1 << 9)) != 0:
                self.dmi_write(DM_DMCONTROL, 1)
                return
            time.sleep(0.002)
        raise RuntimeError("Timeout waiting for core halt")

    def dm_resume(self) -> None:
        self.dmi_write(DM_DMCONTROL, (1 << 30) | 1)
        for _ in range(200):
            if (self.dmi_read(DM_DMSTATUS) & (1 << 17)) != 0:
                self.dmi_write(DM_DMCONTROL, 1)
                return
            time.sleep(0.002)
        raise RuntimeError("Timeout waiting for core resumeack")

    def dm_wait_halted(self, timeout_s: float = 30.0) -> None:
        deadline = time.monotonic() + timeout_s
        while time.monotonic() < deadline:
            if (self.dmi_read(DM_DMSTATUS) & (1 << 9)) != 0:
                return
            time.sleep(0.005)
        raise RuntimeError("Timeout waiting for core to halt on ebreak")

    def dm_wait_abstract(self) -> None:
        for _ in range(200):
            acs = self.dmi_read(DM_ABSTRACTCS)
            if (acs & (1 << 12)) == 0:
                err = (acs >> 8) & 7
                if err != 0:
                    raise RuntimeError(f"Abstract command failed: cmderr={err}")
                return
            time.sleep(0.001)
        raise RuntimeError("Abstract command timeout")

    def dm_read_reg(self, regno: int) -> int:
        self.dmi_write(DM_COMMAND, (2 << 20) | (1 << 17) | regno)
        self.dm_wait_abstract()
        return self.dmi_read(DM_DATA0)

    def dm_write_reg(self, regno: int, val: int) -> None:
        self.dmi_write(DM_DATA0, val)
        self.dmi_write(DM_COMMAND, (2 << 20) | (1 << 17) | (1 << 16) | regno)
        self.dm_wait_abstract()

    def dm_wait_sba(self) -> None:
        for _ in range(200):
            sbcs = self.dmi_read(DM_SBCS)
            if (sbcs & (1 << 21)) == 0:
                if ((sbcs >> 12) & 7) != 0 or (sbcs & (1 << 22)):
                    raise RuntimeError(f"SBA error: sbcs=0x{sbcs:08x}")
                return
            time.sleep(0.001)
        raise RuntimeError("SBA timeout")

    def sba_write(self, addr: int, val: int) -> None:
        self.dmi_write(DM_SBCS, 2 << 17)
        self.dmi_write(DM_SBADDRESS0, addr)
        self.dmi_write(DM_SBDATA0, val)
        self.dm_wait_sba()

    def sba_read(self, addr: int) -> int:
        self.dmi_write(DM_SBCS, (1 << 20) | (2 << 17))
        self.dmi_write(DM_SBADDRESS0, addr)
        self.dm_wait_sba()
        return self.dmi_read(DM_SBDATA0)

    def sba_write_burst32(self, base_addr: int, data: bytes) -> None:
        padded = data + b"\xff" * ((4 - (len(data) % 4)) % 4)
        words = struct.unpack(f"<{len(padded) // 4}I", padded)
        self.dmi_write(DM_SBCS, (2 << 17) | (1 << 16))
        self.dmi_write(DM_SBADDRESS0, base_addr)
        for w in words:
            self.dmi_write(DM_SBDATA0, w)
            self.dm_wait_sba()

    def run_dl_cmd(self, cmd: int, flash_addr: int, mem_addr: int, length: int) -> Tuple[int, int]:
        self.sba_write(DL_MBOX_BASE + 0x00, DL_MBOX_MAGIC)
        self.sba_write(DL_MBOX_BASE + 0x04, cmd)
        self.sba_write(DL_MBOX_BASE + 0x08, flash_addr)
        self.sba_write(DL_MBOX_BASE + 0x0C, mem_addr)
        self.sba_write(DL_MBOX_BASE + 0x10, length)
        self.sba_write(DL_MBOX_BASE + 0x14, 0)
        self.sba_write(DL_MBOX_BASE + 0x18, 0)

        self.dm_write_reg(0x07B1, BOOTROM_DL_ENTRY)
        dcsr = (self.dm_read_reg(0x07B0) | (1 << 15)) & ~(1 << 2)
        self.dm_write_reg(0x07B0, dcsr)

        self.dm_resume()
        self.dm_wait_halted(timeout_s=60.0)

        status = self.sba_read(DL_MBOX_BASE + 0x14)
        result = self.sba_read(DL_MBOX_BASE + 0x18)
        if status != 2:
            raise RuntimeError(f"BootROM download cmd={cmd} failed: status=0x{status:x} result=0x{result:08x}")
        return status, result


def prepare_image(elf_path: Optional[Path], bin_path: Optional[Path], save_alkb: Optional[Path]) -> Tuple[Path, bool]:
    if elf_path is not None:
        elf_bytes = elf_path.read_bytes()
        entry_pc, segments = parse_elf_load_segments(elf_bytes)
        if not segments:
            raise RuntimeError(f"No PT_LOAD segments found in {elf_path}")
        image_bytes, crc, meta = build_alkb_image(entry_pc, segments)
        print(
            f"[PACK] ELF {elf_path} -> ALKB image: {len(image_bytes)} bytes, "
            f"entry=0x{entry_pc:08x}, segments={len(meta)}, crc32=0x{crc:08x}"
        )
        if save_alkb is not None:
            save_alkb.parent.mkdir(parents=True, exist_ok=True)
            save_alkb.write_bytes(image_bytes)
            return save_alkb, False
        fd, tmp_name = tempfile.mkstemp(prefix="alkaid_alkb_", suffix=".bin")
        os.close(fd)
        tmp_path = Path(tmp_name)
        tmp_path.write_bytes(image_bytes)
        return tmp_path, True

    assert bin_path is not None
    if not bin_path.is_file():
        raise FileNotFoundError(f"Binary image not found: {bin_path}")
    return bin_path, False


def _tcl_escape(path: Path) -> str:
    return str(path.resolve()).replace("\\", "/")


def download_via_openocd_rpc(args: argparse.Namespace, img_path: Optional[Path]) -> None:
    flash_tcl = Path(args.flash_tcl)
    if not flash_tcl.is_file():
        raise FileNotFoundError(f"OpenOCD Flash Tcl helper not found: {flash_tcl}")

    rpc = OpenOcdTclRpcClient(args.host, args.port)
    try:
        print(f"[OPENOCD-RPC] Connected to OpenOCD Tcl RPC at {args.host}:{args.port}")
        # Source helper procs into the running OpenOCD instance
        src_resp = rpc.run(f'capture {{source "{_tcl_escape(flash_tcl)}"}}')
        if src_resp:
            print(src_resp)

        if args.jedec_only:
            out = rpc.run("capture {alkaid_flash_read_jedec}")
            print(out)
            return

        assert img_path is not None
        verify_flag = 0 if args.no_verify else 1
        reboot_flag = 0 if args.no_reboot else 1
        cmd = (
            f'capture {{alkaid_flash_download "{_tcl_escape(img_path)}" '
            f"0x{args.flash_addr:x} 0x{args.sram_buf:x} {args.chunk_size} "
            f"{verify_flag} {reboot_flag}}}"
        )
        out = rpc.run(cmd)
        if out:
            print(out)
        if "Error:" in out or "failed:" in out:
            raise RuntimeError(f"OpenOCD reported download error:\n{out}")
    finally:
        rpc.close()


def download_via_openocd_cli(args: argparse.Namespace, img_path: Optional[Path]) -> None:
    openocd_bin = args.openocd_bin or shutil.which("openocd")
    if not openocd_bin or not Path(openocd_bin).exists():
        raise RuntimeError(
            "OpenOCD binary not found. Install openocd, pass --openocd-bin /path/to/openocd, "
            "or use --backend rbb when targeting `make jtag_sim`."
        )

    openocd_cfg = Path(args.openocd_cfg)
    flash_tcl = Path(args.flash_tcl)
    if not openocd_cfg.is_file():
        raise FileNotFoundError(f"OpenOCD config not found: {openocd_cfg}")
    if not flash_tcl.is_file():
        raise FileNotFoundError(f"OpenOCD Flash Tcl helper not found: {flash_tcl}")

    env = os.environ.copy()
    env["JTAG_RBB_HOST"] = args.rbb_host
    env["JTAG_RBB_PORT"] = str(args.rbb_port)

    if args.jedec_only:
        tcl_cmd = "alkaid_flash_read_jedec; shutdown"
    else:
        assert img_path is not None
        verify_flag = 0 if args.no_verify else 1
        reboot_flag = 0 if args.no_reboot else 1
        tcl_cmd = (
            f'alkaid_flash_download "{_tcl_escape(img_path)}" '
            f"0x{args.flash_addr:x} 0x{args.sram_buf:x} {args.chunk_size} "
            f"{verify_flag} {reboot_flag}; shutdown"
        )

    cmd = [openocd_bin, "-f", str(openocd_cfg), "-f", str(flash_tcl), "-c", tcl_cmd]
    print(f"[OPENOCD-CLI] Running: {' '.join(cmd)}")
    subprocess.run(cmd, env=env, check=True)


def download_via_rbb(args: argparse.Namespace, img_path: Optional[Path]) -> None:
    client = RbbJtagClient(args.rbb_host, args.rbb_port)
    try:
        client.reset_tap()
        idcode = client.read_idcode()
        print(f"[RBB-DL] Connected to {args.rbb_host}:{args.rbb_port}, IDCODE=0x{idcode:08x}")
        if idcode != 0x1E200A6D:
            raise RuntimeError(f"Unexpected JTAG IDCODE 0x{idcode:08x} (expected 0x1E200A6D)")

        client.dmi_write(DM_DMCONTROL, 1)
        client.dm_halt()

        _, jedec = client.run_dl_cmd(4, 0, 0, 0)
        print(f"[RBB-DL] Flash JEDEC ID = 0x{jedec:08x}")
        if args.jedec_only:
            return

        assert img_path is not None
        data = img_path.read_bytes()
        total = len(data)
        erase_len = ((total + 4095) // 4096) * 4096
        print(f"[RBB-DL] Erasing {erase_len} bytes at Flash 0x{args.flash_addr:06x}...")
        client.run_dl_cmd(1, args.flash_addr, 0, erase_len)

        offset = 0
        while offset < total:
            chunk = data[offset : offset + args.chunk_size]
            cur_flash = args.flash_addr + offset
            client.sba_write_burst32(args.sram_buf, chunk)
            _, prog_n = client.run_dl_cmd(2, cur_flash, args.sram_buf, len(chunk))
            if prog_n != len(chunk):
                raise RuntimeError(f"Program length mismatch at 0x{cur_flash:06x}: {prog_n} != {len(chunk)}")
            if not args.no_verify:
                _, ver_n = client.run_dl_cmd(3, cur_flash, args.sram_buf, len(chunk))
                if ver_n != len(chunk):
                    raise RuntimeError(f"Verify length mismatch at 0x{cur_flash:06x}: {ver_n} != {len(chunk)}")
            offset += len(chunk)
            print(f"[RBB-DL] Programmed{' & verified' if not args.no_verify else ''} {offset}/{total} bytes")

        if not args.no_reboot:
            client.sba_write(args.sram_buf, 0)
            if args.wait_tohost:
                client.sba_write(TOHOST_ADDR, 0)
            print("[RBB-DL] Pulsing ndmreset for QSPI Flash cold boot...")
            client.dmi_write(DM_DMCONTROL, 0x00000003)
            time.sleep(0.02)
            client.dmi_write(DM_DMCONTROL, 0x00000001)

            if args.wait_tohost:
                deadline = time.monotonic() + 30.0
                tohost = 0
                while time.monotonic() < deadline:
                    time.sleep(0.05)
                    tohost = client.sba_read(TOHOST_ADDR)
                    if tohost != 0:
                        break
                print(f"[RBB-DL] Post-reboot tohost = 0x{tohost:08x}")
                if tohost != 1:
                    raise RuntimeError(f"Cold boot did not report tohost == 1 (got 0x{tohost:08x})")

        print("[RBB-DL] Flash download complete.")
    finally:
        client.close()


def main() -> int:
    soc_flash_offset, soc_flash_size = load_soc_flash_conf(REPO_ROOT)
    default_dbg_dir = REPO_ROOT / "deps/hardware-level/src/alkaid/debug"
    parser = argparse.ArgumentParser(
        description="Alkaid SoC JTAG-to-Flash Downloader (unified for OpenOCD simulation & real hardware)"
    )
    src_group = parser.add_mutually_exclusive_group()
    src_group.add_argument("--elf", type=Path, help="Input RISC-V ELF executable (auto-packed to ALKB)")
    src_group.add_argument("--bin", type=Path, help="Input pre-packed ALKB (or raw) binary image")
    parser.add_argument("--save-alkb", type=Path, help="Optional path to save packed ALKB .bin when using --elf")
    parser.add_argument(
        "--backend",
        choices=["openocd-rpc", "openocd-cli", "rbb"],
        default="openocd-rpc",
        help="Backend: openocd-rpc (default, connects to running OpenOCD Tcl port 6666), "
             "openocd-cli (one-shot OpenOCD), or rbb (direct remote_bitbang TCP)",
    )
    parser.add_argument("--host", default="127.0.0.1", help="[openocd-rpc] OpenOCD host (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=6666, help="[openocd-rpc] OpenOCD Tcl RPC port (default: 6666)")
    parser.add_argument("--rbb-host", default="127.0.0.1", help="[rbb/openocd-cli] remote_bitbang host (default: 127.0.0.1)")
    parser.add_argument("--rbb-port", type=int, default=9824, help="[rbb/openocd-cli] remote_bitbang port (default: 9824)")
    parser.add_argument("--openocd-bin", default=None, help="[openocd-cli] Path to openocd executable")
    parser.add_argument("--openocd-cfg", default=str(default_dbg_dir / "alkaid_openocd.cfg"),
                        help="[openocd-cli] Path to OpenOCD target config")
    parser.add_argument("--flash-tcl", default=str(default_dbg_dir / "alkaid_flash_download.tcl"),
                        help="Path to OpenOCD Flash download Tcl helper")
    parser.add_argument("--flash-addr", type=lambda x: int(x, 0), default=soc_flash_offset,
                        help=f"Target Flash byte address (default from make.conf: 0x{soc_flash_offset:06x})")
    parser.add_argument("--allow-unsafe-flash-range", action="store_true",
                        help="Allow erasing/programming outside [SOC_FLASH_APP_OFFSET, +SOC_FLASH_APP_SIZE)")
    parser.add_argument("--sram-buf", type=lambda x: int(x, 0), default=0x80001000,
                        help="SRAM staging buffer address (default: 0x80001000)")
    parser.add_argument("--chunk-size", type=int, default=16384,
                        help="Staging chunk size in bytes (default: 16384)")
    parser.add_argument("--jedec-only", action="store_true", help="Only read Flash JEDEC ID and exit")
    parser.add_argument("--no-verify", action="store_true", help="Skip Flash readback verification")
    parser.add_argument("--no-reboot", action="store_true", help="Skip ndmreset cold boot after programming")
    parser.add_argument("--wait-tohost", action="store_true",
                        help="[rbb] Poll tohost (0x80004080) after reboot and assert == 1")
    args = parser.parse_args()

    if not args.jedec_only and args.elf is None and args.bin is None:
        parser.error("Specify --elf <app.elf>, --bin <image.bin>, or --jedec-only")

    img_path: Optional[Path] = None
    is_tmp = False
    try:
        if not args.jedec_only:
            img_path, is_tmp = prepare_image(args.elf, args.bin, args.save_alkb)
            validate_flash_range(
                args.flash_addr,
                img_path.stat().st_size,
                soc_flash_offset,
                soc_flash_size,
                args.allow_unsafe_flash_range,
            )
        if args.backend == "openocd-rpc":
            download_via_openocd_rpc(args, img_path)
        elif args.backend == "openocd-cli":
            download_via_openocd_cli(args, img_path)
        else:
            download_via_rbb(args, img_path)
    finally:
        if is_tmp and img_path is not None and img_path.exists():
            img_path.unlink()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
