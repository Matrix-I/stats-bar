"""Regression tests for `cocobat.py --ios` (SB-38) and for the Mac's own battery (SB-44).

A diagnostics reply can be a perfectly readable plist and still hold a value of the wrong type, a
capacity sent as text for one. Such a value is to be treated as missing: the oracle here is the
output for the same reply without the key, so these tests never restate how a missing figure looks.

The Mac tests hold `ioreg` to the same rule, and also cover what only it can get wrong: a reply
that is no list of entries at all, which has to end in a message and not in a traceback.

No phone, no battery and no libimobiledevice are needed. The matrix runs in this process, with only the two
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
import struct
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
    return dumps({"IORegistry": present(dict(VALID, **changes))})


def present(entry):
    return {k: v for k, v in entry.items() if v is not MISSING}


def dumps(root):
    """A plist of `root`, including integers too large for plistlib to write."""
    huge = []

    def hold(v):
        if isinstance(v, dict):
            return {k: hold(item) for k, item in v.items()}
        if isinstance(v, list):
            return [hold(item) for item in v]
        if type(v) is int and not LOWEST <= v < ABOVE_HIGHEST:
            huge.append(v)
            return 987650000 + len(huge) - 1
        return v

    # plistlib refuses to write an integer this large but reads one, so it is patched in as text.
    raw = plistlib.dumps(hold(root))
    for number, value in enumerate(huge):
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


# The entry of a MacBook, `ioreg -arn AppleSmartBattery` cut down to the keys that are read and a few
# that are not. MaxCapacity and CurrentCapacity are percentages there, the raw keys are mAh.
ADAPTER = {"Watts": 96, "Name": "96W USB-C Power Adapter", "Description": "pd charger",
           "Voltage": 20000}
MAC = {
    "DeviceName": "bq40z651",
    "Serial": "F8Y0000000000000A",
    "BatterySerialNumber": "F8Y0000000000000B",
    "DesignCapacity": 8694,
    "AppleRawMaxCapacity": 7900,
    "MaxCapacity": 100,
    "AppleRawCurrentCapacity": 6000,
    "CurrentCapacity": 76,
    "CycleCount": 187,
    "Temperature": 3045,
    "Voltage": 12870,
    "Amperage": 2 ** 64 - 1200,
    "IsCharging": False,
    "ExternalConnected": True,
    "FullyCharged": False,
    "AvgTimeToEmpty": 312,
    "AvgTimeToFull": 65535,
    # 15/06/2022, packed as Intel Macs do.
    "ManufactureDate": (42 << 9) | (6 << 5) | 15,
    "AdapterDetails": ADAPTER,
    "BatteryInstalled": True,
}

# The text report picks its rows and its status line from these three, so a value has to be checked
# in each state: the time to full, for one, is only ever printed while charging.
STATES = [
    {"ExternalConnected": True, "IsCharging": False, "FullyCharged": False},
    {"ExternalConnected": True, "IsCharging": True, "FullyCharged": False, "AvgTimeToFull": 45},
    {"ExternalConnected": False, "IsCharging": False, "FullyCharged": False},
    {"ExternalConnected": True, "IsCharging": False, "FullyCharged": True},
]

# Each key, with the keys that have to be absent for it to be read at all.
MAC_NUMBER_KEYS = {
    "DesignCapacity": (), "AppleRawMaxCapacity": (), "MaxCapacity": ("AppleRawMaxCapacity",),
    "AppleRawCurrentCapacity": (), "CurrentCapacity": ("AppleRawCurrentCapacity",),
    "CycleCount": (), "Temperature": (), "Voltage": (), "Amperage": (), "AvgTimeToEmpty": (),
    "AvgTimeToFull": (), "ManufactureDate": (),
}
MAC_TEXT_KEYS = {"DeviceName": (), "Serial": (), "BatterySerialNumber": ("Serial",)}
MAC_BOOL_KEYS = ["IsCharging", "ExternalConnected", "FullyCharged"]

NOT_BOOLS = [1, 0, "Yes", "No", "", 1.0, [1], [], {"a": 1}, {}, b"ab", b"",
             datetime.datetime(2020, 1, 1)]
NOT_DICTS = ["abc", "", 1, 0, True, False, 1.5, [1], [{"Watts": 96}], [], b"ab", b"",
             datetime.datetime(2020, 1, 1)]


def deeply_nested_binary_plist(depth=5000):
    """Arrays nested too deep to be read, in the binary format, whose parser recurses. plistlib
    cannot write it for the same reason, so the records are laid out here."""
    records = [b"\xa1" + struct.pack(">H", i + 1) for i in range(depth)] + [b"\xa0"]
    out, offsets = b"bplist00", []
    for record in records:
        offsets.append(len(out))
        out += record
    table = len(out)
    out += b"".join(struct.pack(">I", offset) for offset in offsets)
    return out + struct.pack(">6xBBQQQ", 4, 2, len(records), 0, table)


class MacReadTest(unittest.TestCase):

    def output(self, raw, *flags):
        stdout = io.StringIO()
        with mock.patch.object(cocobat, "run", lambda cmd, timeout=5: raw), \
                mock.patch.object(cocobat, "USE_COLOR", False), \
                mock.patch.object(cocobat.sys, "platform", "darwin"), \
                mock.patch.object(sys, "argv", ["cocobat.py", *flags]), \
                contextlib.redirect_stdout(stdout):
            cocobat.main()
        return stdout.getvalue()

    def both(self, entry):
        raw = dumps([present(entry)])
        return self.output(raw, "--json"), self.output(raw)

    def assert_read_as_missing(self, key, values, without=(), inside=None):
        for number, state in enumerate(STATES):
            base = dict(MAC, **state)
            base.update({other: MISSING for other in without})

            def entry(value):
                if inside is None:
                    return dict(base, **{key: value})
                nested = dict(base[inside], **{key: value})
                nested.update({other: MISSING for other in without})
                return dict(base, **{inside: present(nested)})

            expected = self.both(entry(MISSING))
            for value in values:
                with self.subTest(key=key, state=number, value=repr(value)[:40]):
                    self.assertEqual(self.both(entry(value)), expected)

    def test_a_valid_entry_is_read(self):
        self.assertEqual(json.loads(self.both(MAC)[0]), {
            "device": "bq40z651", "serial": "F8Y0000000000000A", "design_mAh": 8694,
            "full_charge_mAh": 7900, "current_mAh": 6000, "charge_pct": 75.9, "health_pct": 90.9,
            "cycle_count": 187, "temperature_c": 30.4, "voltage_v": 12.87, "amperage_a": -1.2,
            "power_w": -15.4, "charging": False, "plugged_in": True, "fully_charged": False,
            "time_to_empty_min": 312, "time_to_full_min": 65535, "adapter_w": 96,
            "adapter_name": "96W USB-C Power Adapter", "mfg_date": "15/06/2022",
        })

    def test_a_number_of_the_wrong_type_is_read_as_missing(self):
        for key, without in MAC_NUMBER_KEYS.items():
            self.assert_read_as_missing(key, NOT_NUMBERS, without)

    def test_a_number_that_cannot_be_a_figure_is_read_as_missing(self):
        for key, without in MAC_NUMBER_KEYS.items():
            self.assert_read_as_missing(key, UNUSABLE_NUMBERS, without)

    def test_a_time_that_is_not_a_whole_number_is_read_as_missing(self):
        # Minutes are formatted as integers, so even 90.0 cannot be printed.
        for key in ("AvgTimeToEmpty", "AvgTimeToFull"):
            self.assert_read_as_missing(key, [90.5, 90.0])

    def test_a_text_that_is_not_text_is_read_as_missing(self):
        for key, without in MAC_TEXT_KEYS.items():
            self.assert_read_as_missing(key, NOT_STRINGS, without)

    def test_a_flag_that_is_not_a_boolean_is_read_as_missing(self):
        for key in MAC_BOOL_KEYS:
            self.assert_read_as_missing(key, NOT_BOOLS)

    def test_adapter_details_that_are_no_dictionary_are_read_as_missing(self):
        self.assert_read_as_missing("AdapterDetails", NOT_DICTS)

    def test_a_wrong_value_inside_the_adapter_details_is_read_as_missing(self):
        self.assert_read_as_missing("Watts", NOT_NUMBERS + UNUSABLE_NUMBERS,
                                    inside="AdapterDetails")
        self.assert_read_as_missing("Name", NOT_STRINGS, inside="AdapterDetails")
        self.assert_read_as_missing("Description", NOT_STRINGS, ("Name",),
                                    inside="AdapterDetails")

    def test_a_fallback_stands_in_for_a_value_of_the_wrong_type(self):
        entry = dict(MAC, AppleRawMaxCapacity="7900", AppleRawCurrentCapacity="6000", Serial=1,
                     AdapterDetails=dict(ADAPTER, Name=1))
        read = json.loads(self.both(entry)[0])
        self.assertEqual(
            (read["full_charge_mAh"], read["current_mAh"], read["serial"], read["adapter_name"]),
            (100, 76, "F8Y0000000000000B", "pd charger"))

    def message(self, raw, *flags):
        with self.assertRaises(SystemExit) as end:
            self.output(raw, *flags)
        # A string is printed to stderr and gives exit status 1.
        self.assertIsInstance(end.exception.code, str)
        return end.exception.code

    def assert_ends_in_a_message(self, replies):
        """A reply that cannot be read, which must not pass for a Mac without a battery."""
        no_battery = self.message(dumps([]))
        for raw in replies:
            for flags in ((), ("--json",)):
                with self.subTest(reply=raw[-60:], flags=flags):
                    self.assertNotEqual(self.message(raw, *flags), no_battery)

    def test_a_reply_that_is_no_plist_ends_in_a_message(self):
        whole = dumps([MAC])
        self.assert_ends_in_a_message([
            b"ioreg: error", b"<?xml version='1.0'?><plist><array>", whole[:len(whole) // 2],
            b"bplist00 damaged", b"<plist><integer>x</integer></plist>",
            b"<plist><date>x</date></plist>",
            b"<?xml version='1.0' encoding='nope'?><plist><array/></plist>",
            deeply_nested_binary_plist(),
        ])

    def test_a_reply_that_is_no_list_of_entries_ends_in_a_message(self):
        self.assert_ends_in_a_message(
            [dumps(root) for root in (MAC, "abc", 5, 1.5, True, b"ab",
                                      datetime.datetime(2020, 1, 1))])

    def test_an_entry_that_is_no_dictionary_ends_in_a_message(self):
        self.assert_ends_in_a_message(
            [dumps([entry]) for entry in ("abc", "", 5, 0, True, [MAC], [], b"ab",
                                          datetime.datetime(2020, 1, 1))])

    def test_a_reply_without_a_battery_ends_in_a_message(self):
        for raw in (b"", b"\n", dumps([])):
            with self.subTest(reply=raw[-60:]):
                self.message(raw)


@unittest.skipUnless(sys.platform == "darwin", "the Mac reader refuses to start elsewhere")
class MacProcessTest(unittest.TestCase):
    """The script as a user starts it, against a stand-in for ioreg."""

    def run_with(self, raw):
        with tempfile.TemporaryDirectory() as tools:
            reply_path = os.path.join(tools, "reply.plist")
            with open(reply_path, "wb") as f:
                f.write(raw)
            stub = os.path.join(tools, "ioreg")
            with open(stub, "w") as f:
                f.write('#!/bin/sh\n/bin/cat "%s"\n' % reply_path)
            os.chmod(stub, 0o755)
            env = {"PATH": tools + ":/usr/bin:/bin",
                   "PYTHONDONTWRITEBYTECODE": "1",
                   "PYTHONIOENCODING": "utf-8",
                   "HOME": os.environ.get("HOME", tools)}
            return subprocess.run([sys.executable, SCRIPT], env=env, capture_output=True,
                                  encoding="utf-8", timeout=30)

    def test_a_reply_with_a_value_of_the_wrong_type_is_still_reported(self):
        result = self.run_with(dumps([dict(MAC, DesignCapacity="8694")]))
        self.assertEqual((result.returncode, result.stderr[-300:]), (0, ""))
        self.assertIn("Cycle count    187", result.stdout)

    def test_a_reply_that_is_no_plist_ends_without_a_traceback(self):
        result = self.run_with(b"ioreg: error")
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("Traceback", result.stderr)


if __name__ == "__main__":
    unittest.main()
