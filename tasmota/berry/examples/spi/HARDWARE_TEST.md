# Berry SPI: CC1101 hardware verification

Verified on 2026-11-28 with the firmware built from commit `e721c1e41`.

- ESP32-D0WDQ6, revision 1.0, 40 MHz crystal, 4 MB flash.
- Tasmota 15.0.1, Arduino core 3.1.3.
- CC1101: PARTNUM `0x00`, VERSION `0x14`.
- SPI mode 0, MSB first; CLK 18, MISO 19, MOSI 23, CS 5 (Output Hi).
- GDO0 on GPIO21, configured as Counter 1_n; debounce disabled.

| Check | Result |
| --- | --- |
| Identity reads at 100 kHz | 32 PARTNUM + 32 VERSION reads, all matched |
| Identity reads at 1 MHz | 32 PARTNUM + 32 VERSION reads, all matched |
| Identity reads at 4 MHz | 32 PARTNUM + 32 VERSION reads, all matched |
| Burst configuration read/write | SYNC1/SYNC0 changed to AA55 and read back; original D391 restored |
| Duplicate CS claim | configuration_error; original device remained usable |
| Wrong ready level, 2000 us timeout | timeout_error; CS read HIGH after cleanup |
| Read after ready timeout | VERSION remained 0x14 |
| BrRestart with an open SPI object | Claim released; a new object opened and read VERSION correctly |
| GDO0 / Counter | IOCFG0 constant-output inversion produced 16 falling edges; Counter increased by exactly 16 |
| GPIO input levels during GDO0 test | All 16 HIGH and all 16 LOW checks matched |
| ESP32 software restart | Wi-Fi and GPIO configuration persisted; PARTNUM/VERSION and Counter read correctly |

The radio was put into IDLE before configuration writes. GDO0 was set to
constant LOW before enabling Counter. At the end, IOCFG0 was set to `0x06`
(packet synchronization/end indication), with MARCSTATE `0x01` (IDLE).
No STX command or RF packet transmission was used.

PARTNUM and VERSION are status registers at 0x30 and 0x31. Their SPI read
headers are **F0 and F1** (`address | 0xC0`), not C0/C1. The earlier VERSION
example was corrected after this hardware check. C0/C1 read configuration
registers 0x00/0x01 in burst mode.

This verifies SPI transport, resource cleanup and the existing Counter
mechanism. It does not verify Mirtek requests/responses, RX FIFO service
latency, packet loss under Wi-Fi load, arbitrary shared-bus peripherals,
or a full power cycle of the CC1101. A Berry radio driver still needs to
initialize the chip, including IOCFG0, on startup; Counter is an edge
counter, not a native packet receiver.
