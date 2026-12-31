"""Keep xpad polling the 2dc8:3106 receiver across reconnects."""
from pathlib import Path
import time


def devices():
    for dev in Path("/sys/bus/usb/devices").glob("*"):
        try:
            if (dev / "idVendor").read_text().strip() != "2dc8":
                continue
            if (dev / "idProduct").read_text().strip() == "3106":
                for event in dev.glob("*:1.*/input/input*/event*"):
                    yield Path("/dev/input") / event.name
        except OSError:
            continue


while True:
    for node in devices():
        try:
            with node.open("rb", buffering=0) as pad:
                print(f"holding {node}", flush=True)
                while pad.read(65536):
                    pass
        except OSError as err:
            print(err, flush=True)
    time.sleep(2)
