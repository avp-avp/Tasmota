# Mirtek Star over CC1101

Requires `USE_SPI`, `USE_BERRY_SPI` and `USE_COUNTER` on ESP32; see the
[SPI build/API instructions](../spi/README.md). Radio and protocol run in Berry.

Configure the Tasmota GPIO template:

| GPIO | Tasmota role | CC1101 |
| --- | --- | --- |
| 18 | SPI CLK 1 | SCK |
| 19 | SPI MISO 1 | SO |
| 23 | SPI MOSI 1 | SI |
| 5 | Output Hi | CSn |
| 21 | Counter 1_n | GDO0 |

Configure Counter for falling edges without debounce:

```text
Backlog CounterType1 0; CounterDebounce 0; CounterDebounceLow 0; CounterDebounceHigh 0; SetOption79 0; SetOption159 0
```

Debounce settings affect all counters. Do not combine this setup with zero-cross dimming.

## Installation and meter address

Upload `cc1101.be`, `mirtek_star.be` and `mirtek.be` from
`tasmota/berry/drivers/` to the root of the Tasmota filesystem. Merge this
example's `autoexec.be` into any existing bootstrap. Scripts are uploaded
separately; they are not embedded in firmware.

Save `mirtek_config.example.json` as `/mirtek_config.json`. The `address` key is required. Set it to
the meter's Star address as a decimal integer from 0 to 65534 (65535 is
broadcast). Obtain it from the old gateway or meter communication settings;
it is not necessarily the factory serial number. Example `12345` is fictional
and equals hex `0x3039`; the codec handles byte order. PIN `00000000` is four
bytes in hex, independent of the address. Preserve other settings when editing
an existing configuration.

Upload the file through **Manage File system**, run `BrRestart`, then
`MirtekStatus` to check Address and Running. With a positive period an All
cycle starts automatically; check `Status 10` afterwards for readings and ages.
A wrong address normally times out. Changing the JSON requires Berry restart.

## Commands and readings

```text
MirtekRead All
MirtekRead Energy
MirtekRead Instant
MirtekStatus
MirtekPeriod 600
Status 10
```

Energy (05/00) and Instant (2B/00) are queried sequentially with a one-second gap.
Each waits up to `timeout_ms` (default 2000) and retries once on response timeout.
Meter errors and transport exceptions finish that request without retry; the
next queued request still runs. Concurrent reads return Busy.

`period` defaults to 600 seconds; 0 disables automatic polling. `MirtekPeriod`
changes it for this session; edit JSON for persistence. `Br meter.stop()` stops
the driver. Restart Berry to load it again.

Measurements appear through native `Status 10`, `tele/<Topic>/SENSOR` under
`Mirtek`, and the main web page. Energy contains Total, TariffSum, T1–T4 in kWh,
Decimals and KU/KI. Instant contains Power (W), ReactivePower (var), Frequency
(Hz), PowerFactor, Voltage (V) and Current (A) arrays, KU/KI. Unsigned energy
counters retain exact decimal precision. There are no separate MQTT topics.

Each group retains its last good sample and independent AgeSeconds on failure.
Error lists the groups whose latest request failed. Each group clears its own
error on its next successful read. Age saturates at 2147483647 seconds. Telemetry follows TelePeriod independently
of polling; page refreshes do not send requests. Raw frames are not retained.

The profile is 433.86865 MHz GFSK from the working gateway. Only the verified
30-byte response layouts, variable-length packets up to 60 bytes and
APPEND_STATUS disabled are supported. Other meter variants, shared-bus stress
and full CC1101 power-cycle startup remain unverified.
