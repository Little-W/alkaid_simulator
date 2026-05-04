#!/usr/bin/env python3
import argparse
import os
import select
import subprocess
import sys
import termios
import tty


BAUDS = {
    9600: termios.B9600,
    19200: termios.B19200,
    38400: termios.B38400,
    57600: termios.B57600,
    115200: termios.B115200,
    230400: termios.B230400,
    460800: termios.B460800,
    921600: termios.B921600,
}


def configure_serial(fd, baud):
    speed = BAUDS.get(baud)
    if speed is None:
        raise SystemExit(f"Unsupported baud rate: {baud}")

    attrs = termios.tcgetattr(fd)
    attrs[0] = termios.IGNPAR
    attrs[1] = 0
    attrs[2] = speed | termios.CLOCAL | termios.CREAD | termios.CS8
    attrs[2] &= ~termios.PARENB
    attrs[2] &= ~termios.CSTOPB
    if hasattr(termios, "CRTSCTS"):
        attrs[2] &= ~termios.CRTSCTS
    attrs[3] = 0
    attrs[4] = speed
    attrs[5] = speed
    attrs[6][termios.VMIN] = 0
    attrs[6][termios.VTIME] = 1
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    termios.tcflush(fd, termios.TCIOFLUSH)


def open_serial(device, baud, sudo_fix):
    try:
        fd = os.open(device, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    except PermissionError:
        if not sudo_fix:
            raise
        print(f"No permission to open {device}.")
        print(f"Enter your sudo password to run: sudo chmod a+rw {device}")
        ret = subprocess.run(["sudo", "chmod", "a+rw", device], check=False)
        if ret.returncode != 0:
            raise SystemExit(f"Permission fix failed for {device}")
        fd = os.open(device, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)

    configure_serial(fd, baud)
    return fd


def terminal_loop(fd):
    old_stdin = termios.tcgetattr(sys.stdin.fileno())
    tty.setraw(sys.stdin.fileno())
    try:
        print("\r\nRT-Thread UART terminal. Press Ctrl-] to exit.\r\n", end="", flush=True)
        while True:
            readable, _, _ = select.select([fd, sys.stdin.fileno()], [], [])
            if fd in readable:
                try:
                    data = os.read(fd, 4096)
                except BlockingIOError:
                    data = b""
                if data:
                    os.write(sys.stdout.fileno(), data)
            if sys.stdin.fileno() in readable:
                data = os.read(sys.stdin.fileno(), 1024)
                if b"\x1d" in data:
                    break
                if data:
                    os.write(fd, data)
    finally:
        termios.tcsetattr(sys.stdin.fileno(), termios.TCSANOW, old_stdin)
        os.close(fd)
        print("\r\nRT-Thread terminal closed.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", default="/dev/ttyUSB0")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--variant", default="unknown")
    parser.add_argument("--sudo-fix", action="store_true")
    args = parser.parse_args()

    print(f"Variant: {args.variant}")
    print(f"Device: {args.device} @ {args.baud}")
    if not os.path.exists(args.device):
        raise SystemExit(f"Serial device not found: {args.device}")

    fd = open_serial(args.device, args.baud, args.sudo_fix)
    terminal_loop(fd)


if __name__ == "__main__":
    main()
