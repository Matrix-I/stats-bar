"""Regression tests for `cocobat.py --ios` (SB-38).

A diagnostics reply can be a perfectly readable plist and still hold a value of the wrong type, a
capacity sent as text for one. Such a value is to be treated as missing: the oracle here is the
output for the same reply without the key, so these tests never restate how a missing figure looks.

No phone and no libimobiledevice are needed. The matrix runs in this process, with only the two
boundaries replaced (`run` and `shutil.which`), because starting the script for every case takes
too long to be run often. A few tests do start it, with stand-in executables first on PATH, to
cover the real flow.

    python3 -m unittest discover -s Tests/cocobat
"""

import contextlib
import datetime
import importlib.util
import io
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "cocobat.py")


def load_script():
    """cocobat.py as a module, leaving no __pycache__ in the repository."""
    spec = importlib.util.spec_from_file_location("cocobat", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    with mock.patch.object(sys, "dont_write_bytecode", True):
        spec.loader.exec_module(module)
    return module


cocobat = load_script()

VALID = {
    "DesignCapacity": 3000,
    "AppleRawMaxCapacity": 2700,
    "NominalChargeCapacity": 2800,
    "AppleRawCurrentCapacity": 1350,
    "Temperature": 3000,
    "Voltage": 4000,
    "CycleCount": 100,
    "Serial": "SN1",
}

NUMBER_KEYS = [key for key in VALID if key != "Serial"]

# Every plist type that is not a number. The empty ones matter too: they are falsy, so some keys
# already survive them by accident while others (Temperature) do not.
NOT_NUMBERS = ["1234", "abc", "", True, False, [1], [], {"a": 1}, {}, b"ab", b"",
               datetime.datetime(2020, 1, 1)]
NOT_STRINGS = [1234, 0, True, False, 1234.5, [1], [], {"a": 1}, {}, b"ab", b"",
               datetime.datetime(2020, 1, 1)]

# A plist integer from a device is at most 64 bits, signed or unsigned.
LOWEST, ABOVE_HIGHEST = -(2 ** 63), 2 ** 64

# Numbers by type that no battery figure can be.
UNUSABLE_NUMBERS = [float("nan"), float("inf"), float("-inf"), 1e308, 10 ** 400,
                    ABOVE_HIGHEST, LOWEST - 1]

MISSING = object()


def reply(**changes):
    """A diagnostics reply: the valid entry with `changes` applied, MISSING removing a key."""
    entry = {k: v for k, v in dict(VALID, **changes).items() if v is not MISSING}
    huge = {k: v for k, v in entry.items()
            if type(v) is int and not LOWEST <= v < ABOVE_HIGHEST}
    # plistlib refuses to write an integer this large but reads one, so it is patched in as text.
    for number, key in enumerate(huge):
        entry[key] = 987650000 + number
    raw = plistlib.dumps({"IORegistry": entry})
    for number, value in enumerate(huge.values()):
        raw = raw.replace(str(987650000 + number).encode(), str(value).encode())
    return raw


class IOSReadTest(unittest.TestCase):

    def output(self, raw, *flags):
        answers = {"idevice_id": b"UDID1\n", "ideviceinfo": b"stand-in\n",
                   "idevicediagnostics": raw}
        stdout = io.StringIO()
        with mock.patch.object(cocobat, "run", lambda cmd, timeout=5: answers[cmd[0]]), \
                mock.patch.object(cocobat.shutil, "which", lambda tool: tool), \
                mock.patch.object(cocobat, "USE_COLOR", False), \
                mock.patch.object(sys, "argv", ["cocobat.py", "--ios", *flags]), \
                contextlib.redirect_stdout(stdout):
            # Returning at all is exit code 0: main() raises SystemExit otherwise.
            cocobat.main()
        return stdout.getvalue()

    def device(self, raw):
        return json.loads(self.output(raw, "--json"))[0]

    def assert_read_as_missing(self, keys, values):
        for key in keys:
            # The nominal capacity is only read when there is no raw one to read first.
            others = {"AppleRawMaxCapacity": MISSING} if key == "NominalChargeCapacity" else {}
            absent = reply(**others, **{key: MISSING})
            expected = (self.output(absent, "--json"), self.output(absent))
            for value in values:
                with self.subTest(key=key, value=repr(value)[:40]):
                    raw = reply(**others, **{key: value})
                    self.assertEqual((self.output(raw, "--json"), self.output(raw)), expected)

    def test_valid_values_are_read(self):
        device = self.device(reply())
        del device["udid"], device["name"], device["model"], device["ios"]
        self.assertEqual(device, {
            "serial": "SN1", "design_mAh": 3000, "full_charge_mAh": 2700, "current_mAh": 1350,
            "health_pct": 90.0, "charge_pct": 50.0, "cycle_count": 100, "temperature_c": 30.0,
            "voltage_v": 4.0,
        })

    def test_a_cycle_count_of_zero_is_shown(self):
        raw = reply(CycleCount=0)
        self.assertEqual(self.device(raw)["cycle_count"], 0)
        self.assertRegex(self.output(raw), r"Cycle count +0\n")

    def test_negative_and_fractional_numbers_are_still_read(self):
        device = self.device(reply(DesignCapacity=3000.5, CycleCount=-5))
        self.assertEqual((device["design_mAh"], device["cycle_count"]), (3000.5, -5))

    def test_a_negative_temperature_sent_unsigned_is_still_read(self):
        for bits in (32, 64):
            with self.subTest(bits=bits):
                device = self.device(reply(Temperature=2 ** bits - 500))
                self.assertEqual(device["temperature_c"], -5.0)

    def test_missing_values_are_reported_as_missing(self):
        device = self.device(reply(**{key: MISSING for key in VALID}))
        self.assertEqual(device["serial"], "")
        for field in ("design_mAh", "full_charge_mAh", "current_mAh", "health_pct", "charge_pct",
                      "cycle_count", "temperature_c", "voltage_v"):
            self.assertIsNone(device[field], field)

    def test_a_number_of_the_wrong_type_is_read_as_missing(self):
        self.assert_read_as_missing(NUMBER_KEYS, NOT_NUMBERS)

    def test_a_serial_that_is_not_text_is_read_as_missing(self):
        self.assert_read_as_missing(["Serial"], NOT_STRINGS)

    def test_a_number_that_cannot_be_a_figure_is_read_as_missing(self):
        self.assert_read_as_missing(NUMBER_KEYS, UNUSABLE_NUMBERS)

    def test_the_nominal_capacity_stands_in_for_a_raw_capacity_of_the_wrong_type(self):
        device = self.device(reply(AppleRawMaxCapacity="2700"))
        self.assertEqual(device["full_charge_mAh"], 2800)


class IOSProcessTest(unittest.TestCase):
    """The script as a user starts it, against stand-ins for the three libimobiledevice tools."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.tools = directory.name
        self.reply_path = os.path.join(self.tools, "reply.plist")
        self.stub("idevice_id", "echo UDID1")
        self.stub("ideviceinfo", "echo stand-in")
        self.stub("idevicediagnostics", '/bin/cat "%s"' % self.reply_path)

    def stub(self, name, command):
        path = os.path.join(self.tools, name)
        with open(path, "w") as f:
            f.write("#!/bin/sh\n" + command + "\n")
        os.chmod(path, 0o755)

    def device(self, raw):
        with open(self.reply_path, "wb") as f:
            f.write(raw)
        env = {"PATH": self.tools + ":/usr/bin:/bin",
               "PYTHONDONTWRITEBYTECODE": "1",
               "PYTHONIOENCODING": "utf-8",
               # Without it macOS's python3 cannot find its bytecode cache and starts far slower.
               "HOME": os.environ.get("HOME", self.tools)}
        result = subprocess.run([sys.executable, SCRIPT, "--ios", "--json"], env=env,
                                capture_output=True, encoding="utf-8", timeout=30)
        self.assertEqual((result.returncode, result.stderr[-300:]), (0, ""))
        return json.loads(result.stdout)[0]

    def test_a_valid_reply_is_read(self):
        device = self.device(reply())
        self.assertEqual((device["health_pct"], device["serial"]), (90.0, "SN1"))

    def test_a_reply_with_a_value_of_the_wrong_type_is_still_reported(self):
        device = self.device(reply(DesignCapacity="3000"))
        self.assertEqual((device["design_mAh"], device["health_pct"], device["charge_pct"]),
                         (None, None, 50.0))


if __name__ == "__main__":
    unittest.main()
