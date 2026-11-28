# Mirtek Berry live-meter verification

Date: 2026-11-28. ESP32-D0WDQ6 rev 1.0, 4 MB flash, Tasmota 15.0.1
with the native Berry SPI module from `e721c1e41`. CC1101 PARTNUM 00,
VERSION 14; wiring is documented in README.md. No firmware rebuild or
additional WB package installation was used for these Berry drivers.

## Results

- Initial Star vectors passed on the actual ESP32 Berry VM. The expanded
  regression suite passed on the bundled host Berry VM. The published regression fixtures use synthetic addresses, status fields
  and readings, with independently recalculated request/response CRCs. Tests cover CRC,
  repeated escaped bytes, every split boundary of an encoded frame,
  foreign address rejection, meter error status, unsupported payload size,
  signed power factor and exact unsigned 32-bit decimal conversion.
- Energy `05/00` and instantaneous group `2B/00` both received valid,
  correlated responses from the configured meter. Energy data has 30 bytes;
  instantaneous data has 30 bytes, group 0. KU=KI=1.
- Five consecutive All cycles completed: 10 successful requests, 20 radio
  fragments, 0 retries, 0 rejected frames, 0 FIFO errors/overflows. Repeated
  commands returned Busy rather than sending simultaneous requests.
- A separate 10-second scheduler test completed one All cycle successfully.
  The final production configuration uses 600 seconds.
- A simulated silent transport performed two attempts, then timed out and
  retained the previous good readings. It performed no RF transmission.
  The real radio was restored and subsequently completed a scheduled cycle.
- A real instantaneous response contained 73 11 byte stuffing; decoding and
  CRC succeeded. Energy used 30- and 17-byte RF payloads, whose internal
  prefixes were 29 and 16. An escaped instantaneous response used 30- and
  18-byte RF payloads with prefixes 29 and 17. Prefixes therefore matched
  encoded Star fragment sizes in these captures. Timestamps are FIFO-drain
  times, not hardware arrival timestamps.
- Native `Status 10` returned `StatusSNS.Mirtek` with numeric Energy/Instant
  data and independent ages. Actual MQTT reception was verified at
  `tele/mirtek-gateway/SENSOR` after the user configured MQTT. TelePeriod
  was temporarily changed to 10 and restored to 300. No legacy mirtek/*
  topics or MQTT subscription are implemented in the final driver.
- Startup after Berry VM restart was verified. A subsequent status capture
  after restart reported both requests successful, without retries, errors or
  overflows. Actual meter addresses and readings are omitted from this report.

The README telemetry example uses fictional readings. During physical checks,
instantaneous values changed between requests, as expected.

The first prototype discarded a response when a FIFO snapshot contained
less than the already consumed packet length. The final transport retains
that length, waits for completion, and bounds the wait; the 10-request
stability run above used this corrected version. Normal RX remained in RX;
the defensive IDLE re-arm counter stayed at zero. A later startup exposed
RXBYTES changing during reception: exhausting the bounded status-read loop
now returns a conservative byte count instead of aborting a valid packet.
Both requests succeeded after this correction and a Berry VM restart.

## Main web page verification

The installed Berry `web_sensor()` callback was checked through Tasmota's
normal `?m=1` home-page refresh endpoint. It returned all 19 Mirtek rows,
including independently aged Energy and Instant data. Displayed energy and
tariffs matched the driver's last good samples; both startup reads completed
without failure. No actual meter address or readings are included here.

A separate object in the actual ESP32 Berry VM used synthetic data to verify
waiting/partial/error/polling states, retaining the exact unsigned energy
string, and showing a fixed error label rather than raw exception HTML.
The live meter instance and its configuration were not altered by this check.
Existing host codec/SPI tests and driver compilation also passed. No firmware
reflash or additional WB package installation was needed.

## Limits

The physical display was not available for an independent visual reading.
CRC, correlation, tariff sums, reference vectors and changing instantaneous
values were checked. No independent calibration claim is made.

Other meter generations, RF interference stress tests, full power cycling
of the CC1101, changed FEC settings and other shared-bus peripherals were
not tested. Do not apply 30-byte layouts to older layouts without a new
decoder. The original profile's FEC bit was deliberately preserved.
