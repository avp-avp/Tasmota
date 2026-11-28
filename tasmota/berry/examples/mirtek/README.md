# Mirtek over CC1101, entirely in Berry

Requires the native `spi` module (`USE_SPI` + `USE_BERRY_SPI`) and
`USE_COUNTER`. No CC1101 or Mirtek-specific C++ driver is required.
Firmware already containing this module does not need reflashing to update
these scripts.

Repository layout: reusable Berry modules live in `tasmota/berry/drivers/`;
this directory contains the bootstrap, configuration example and documentation.
These scripts are filesystem modules, not automatically embedded firmware or
solidified native modules. See `../spi/README.md` for the firmware build flags.

Copy these files to the root of the ESP32's Tasmota filesystem:

- `tasmota/berry/drivers/cc1101.be`: variable-length packet transport.
- `tasmota/berry/drivers/mirtek_star.be`: pure Star codec.
- `tasmota/berry/drivers/mirtek.be`: polling state machine and Tasmota sensor.
- `autoexec.be` from this directory (merge with an existing autoexec).
- `mirtek_config.example.json` as `/mirtek_config.json`, after checking address,
  four-byte PIN in hex, pin mapping and period.

Do not overwrite an existing autoexec without merging it. The native SPI
and Counter GPIO configuration must be saved before loading the driver:
CLK 18, MISO 19, MOSI 23, CS 5 = Output Hi, GDO0 21 = Counter 1_n for the
verified board. CounterType1=0, all CounterDebounce values=0, SetOption79=0,
SetOption159=0; do not use zero-cross dimming in this setup. Debounce options
affect all Counter inputs.

## Usage

All addresses and readings in the examples and regression fixtures are fictional.
Replace the example address before deploying to a real meter.

The example polls meter address 12345, using PIN 00000000, on boot and then
every 600 seconds. A period of 0 disables automatic polling. Each cycle
reads energy (`05/00`, source FF09) and instantaneous parameters (`2B/00`,
source FFFF). The meter destination is always its specific address, never
broadcast. There are no write-meter commands.

Native Tasmota commands, available through console, HTTP and normal command
topics when MQTT is configured:

```text
MirtekRead Energy
MirtekRead Instant
MirtekRead All
MirtekStatus
MirtekPeriod 600
Status 10
```

MirtekRead returns Queued or Busy. There is one outstanding radio request;
All queues two requests with a one-second gap. Each waits up to 2000 ms and
retries once on response timeout. Explicit meter errors and transport exceptions
finish that request without retry. Failure of one request does not skip the next. MirtekPeriod is a runtime override; edit the JSON
file for a persistent change. Stop with `Br meter.stop()`; restart the Berry
VM with `BrRestart` to load the configured instance again.

## Configure the meter address

`address` is the meter's Star protocol address, not automatically its factory
serial number. Obtain it from the existing gateway configuration or the meter's
communication settings; do not derive it from the serial number without the
meter's documented addressing rule.

1. Open `mirtek_config.example.json` locally and save it as `mirtek_config.json`.
   When updating an installed device, download its existing file first and edit
   that copy to preserve the other settings.
2. Set `"address"` to the actual address as a decimal JSON integer, without
   quotes. The driver accepts 0 through 65534; 65535 is broadcast and is rejected.
   For example, `"address": 12345` is fictional. If the known address is given
   as hex `0x3039`, its decimal representation is 12345. Do not reverse bytes:
   the codec handles little-endian encoding on the radio link.
3. Keep `"pin": "00000000"` if that is the meter's PIN; this is independent of
   its address. Preserve the GPIO, SPI and polling settings.
4. Upload the file to `/mirtek_config.json` using Tasmota's **Manage File system**
   page. The example `autoexec.be` must already be installed or merged into the
   existing bootstrap. An edited file does not reconfigure a running instance.
5. Run `BrRestart` in the Tasmota console, then `MirtekStatus`. Check that
   `Address` matches the configured value and `Running` is true. With a positive
   period, startup automatically queues an All cycle.
6. After that cycle completes, inspect `MirtekStatus` and `Status 10`: look for
   updated ages and successful requests. For another manual check, run
   `MirtekRead All`. `Busy` means a cycle is still running; wait for completion.

A wrong address normally produces a response timeout. It does not trigger
address discovery. `MirtekRead` accepts the reading type, not an address;
`MirtekPeriod` changes only the runtime interval. Change the file and restart
Berry to persistently change the meter address. The driver's fallback address
is also a fictional example and must not be relied on for a real installation.

## Main web page

The driver implements Tasmota's `web_sensor()` callback. The normal home-page
sensor table shows total energy, tariff sum, T1-T4, active/reactive power,
frequency, power factor and voltage/current for each phase. Energy is displayed
from exact decimal strings, without float rounding. Labels follow the English
Tasmota UI; units are kWh, W, var, Hz, V and A.

Status and independent energy/instant ages accompany the readings. Until a group
has received a valid answer, its measurement rows are omitted. Failed polls
retain the last good values and their increasing ages. Error details remain in
`MirtekStatus`; the shared-error limitation described below also applies here.
Opening or refreshing the page never starts an additional meter request.

Upload the updated `mirtek.be`, run `BrRestart`, and refresh the main page.
No firmware rebuild or MQTT connection is required for the web display.

## Standard Tasmota telemetry

The driver adds `Mirtek` through `json_append()`. It is included in
`Status 10` (`StatusSNS.Mirtek`) and normal `tele/<Topic>/SENSOR` messages
at Tasmota's TelePeriod. Native command responses use Tasmota's usual
response topics. The scripts contain no MQTT client, subscriptions,
credentials or direct publishes to legacy `mirtek/*` topics.

```json
{
  "Mirtek": {
    "Address": 12345,
    "Busy": false,
    "Error": null,
    "AgeSeconds": {"energy": 5, "instant": 4},
    "Energy": {
      "Total": 1234.56, "TariffSum": 1234.56,
      "T1": 1000.00, "T2": 234.56, "T3": 0, "T4": 0,
      "Decimals": 2, "KU": 1, "KI": 1
    },
    "Instant": {
      "Power": 1234, "ReactivePower": 567, "Frequency": 50.00,
      "PowerFactor": 0.950,
      "Voltage": [230.00, 231.00, 229.00],
      "Current": [1.234, 2.345, 3.456], "KU": 1, "KI": 1
    }
  }
}
```

Energy units are kWh; Power W, ReactivePower var, Frequency Hz, Voltage V,
Current A. Energy counters preserve all 32 bits: the codec keeps exact
unsigned decimal strings and the sensor renderer emits them as JSON
numbers without conversion through Berry float32. Diagnostic MirtekStatus
retains those strings. Total and TariffSum are the two different counters
in the protocol; T1..T4 are tariffs, not phases. KU/KI are reported separately;
the tested meter has both equal to 1. Other transformation semantics have
not been verified.

Energy and instantaneous data have independent ages. On a failed request,
last good data remains; AgeSeconds tracks each group independently. Error is
the shared last error and any successful request clears it, so a subsequent
success can hide the other group's failure. Inspect independent ages and the
failed counter in MirtekStatus. The two groups are not an atomic snapshot.
Telemetry runs independently of polling; no immediate publish or historical
MQTT replay queue is implemented. No zero or
fabricated measurement is published. MirtekStatus additionally reports
radio/decoder counters, bounded raw RX fragments and the last validated
frame. PIN and TX packet contents are not included in diagnostics.

## Transport and protocol boundaries

CC1101 uses the exact 47-byte 433.86865 MHz GFSK profile from the working
Arduino gateway, including the original FEC bit. Its contradictory FEC /
variable-length configuration is preserved deliberately, and was proven
interoperable with the tested meter. This is not a generic RF scanner.

`cc1101.be` exposes low-level register access and configure/send/receive/
recover/close. Packet receive currently assumes variable length, payloads
up to 60 bytes and APPEND_STATUS disabled. TX turnaround uses a bounded
100 ms wait (normally one short RF frame); RX is drained by a short Berry
fast-loop callback. A consumed length is retained across incomplete FIFO
snapshots rather than discarding the frame. All state waits and buffers
are bounded; overflow and timeout recover through IDLE and FIFO flush.

The Star codec validates direction, variant, length, delimiters, escapes,
CRC8, source/destination, command, error status and requested group/type.
It supports the verified 30-byte data layouts only; old 26-byte energy and
25/28-byte instantaneous layouts are rejected. Escape state crosses radio
fragment boundaries. Register status reads use F0/F1 for PARTNUM/VERSION.
The first RF payload byte is excluded from Star; on the tested meter it
matches the number of following encoded Star bytes in that fragment.

No claim is made about an arbitrary shared SPI bus, high-rate RF traffic,
a full CC1101 power cycle or other meter variants. Counter records edges,
not packet data; the radio profile including IOCFG0 must be initialized
on startup. Full power-cycle startup remains to be tested.

## Verification

```sh
python3 tests/berry_spi/run.py --mirtek
```

This uses the bundled real Berry VM, compiles the driver modules without
hardware, and tests reference frames, exact requests, CRC rejection,
fragment splits, repeated escaped bytes, unsigned u32, signed power factor,
meter errors and unsupported layouts, plus the native SPI host tests.

For the ESP32 VM, optionally upload `tests/berry_spi/mirtek_star_test.be`
and run `Br import mirtek_star_test return mirtek_star_test`.
See HARDWARE_TEST.md for the live-meter checks and their limits.
