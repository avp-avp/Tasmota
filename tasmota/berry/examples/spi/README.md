# Berry hardware SPI

Enable `USE_SPI` and `USE_BERRY_SPI` in a Tasmota32 build. `USE_BERRY_SPI`
remains off by default. No CC1101-specific native code is included.

For a reproducible build, add this environment to the local
`platformio_tasmota_cenv.ini` and run `pio run -e tasmota32-berry-spi`.
The standard tasmota32 environment already enables USE_SPI and USE_COUNTER:

```ini
[env:tasmota32-berry-spi]
extends = env:tasmota32
build_flags = ${env:tasmota32.build_flags}
              -DUSE_BERRY_SPI
```

## Pin configuration

Configure bus 1 as SPI CLK / MISO / MOSI in the Tasmota GPIO template.
Both MOSI and MISO are required in this first implementation. CS must be a
valid output pin configured as **Output Hi**. Do not assign it SPI CS or a
native peripheral's CS role. Output Hi reserves the pin and keeps it
inactive at boot. Ready may be the bus MISO pin or a GPIO configured as Input.
Other owners, flash pins and duplicate CS claims are rejected.

For an ESP32 + CC1101 example:

| Physical GPIO | Tasmota role | CC1101 |
| --- | --- | --- |
| 18 | SPI CLK 1 | SCK |
| 19 | SPI MISO 1 | SO |
| 23 | SPI MOSI 1 | SI |
| 5 | Output Hi | CSn |
| 21 | Counter 1_n | GDO0 |

```berry
import spi
var radio = spi.device({
  'bus': 1,
  'cs': 5,
  'hz': 1000000,
  'mode': 0,
  'lsb_first': false,
  'ready_pin': 19,
  'ready_level': 0,
  'ready_timeout_us': 2000
})

# CC1101 status-register read: first received byte is chip status;
# second received byte is VERSION. This does not transmit over RF.
var reply = radio.transfer(bytes('F100'))
print(reply[1])
radio.close()
```

## Contract

`spi.device(options)` uses the already configured global hardware SPI bus.
It initializes that bus on demand using the template pins, only if it has
not been started. It never calls SPI.end() or reinitializes a running bus.

| Option | Default | Allowed |
| --- | --- | --- |
| bus | 1 | Only 1 |
| cs | Required | Physical GPIO, Output Hi |
| hz | 1000000 | 100000..40000000; actual clock depends on hardware divider |
| mode | 0 | 0..3 |
| lsb_first | false | Boolean |
| ready_pin | -1 | -1 disables waiting; otherwise MISO or Input GPIO |
| ready_level | 0 | 0 or 1 |
| ready_timeout_us | 2000 | 1..10000 |

`device.transfer(tx: bytes) -> bytes` performs one full-duplex transaction:
beginTransaction, CS low, optional ready wait, exchange all bytes, CS high,
endTransaction. The reply has the same size as tx, including bytes received
while sending any command/address header. Append dummy bytes to tx to read
additional bytes. The maximum is 256 bytes. An empty input returns empty
bytes without selecting the device. No chip-select is held between calls.
The input is not modified. Output is an independent Berry bytes object.

Types/ranges are validated before selecting CS. Ready timeout releases CS
and the SPI transaction before raising `timeout_error`; no data is clocked
on that path. No Berry callback, allocation or exception occurs while CS is
active. `type_error` / `value_error` report invalid arguments;
`configuration_error` reports pin/bus conflicts; `io_error` reports a
closed device or unavailable bus. Arduino's transferBytes has no return
status, so the module cannot detect an electrically disconnected peripheral.

`device.close()` is idempotent and leaves CS high. The CS claim is also
released when the object is garbage-collected or the Berry VM is deleted
(e.g. BrRestart). Calling init() again on an existing object is rejected;
create a new object after close().

Use the normal SPI transaction discipline for all users of a shared bus.
This module does not retrofit locking into other Tasmota drivers that bypass
transactions. Validate coexisting peripherals separately; a dedicated radio
bus is the initial test configuration.

## GDO0 through the existing Counter

With CC1101 IOCFG0=0x06, falling GDO0 edges signal the end of RX/TX or a
packet rejection. Use Counter 1_n, not the CC1101 GDO0 role. Keep
USE_COUNTER enabled (the standard tasmota32 build enables it) and configure (these debounce settings affect all counters):

```text
Backlog CounterType1 0; CounterDebounce 0; CounterDebounceLow 0; CounterDebounceHigh 0; SetOption79 0; SetOption159 0
```

Do not combine this setup with zero-cross dimming. In Berry,
`gpio.counter_read(0)` reads Counter1. Keep the last observed value and
check for changes from a short fast-loop handler; do not reset the counter
on each read. Always inspect the radio state and RXBYTES before reading
FIFO: an edge does not necessarily represent a valid received packet.

Counter records edges; it does not drain FIFO, preserve packet data or run
Berry immediately. Measure service delays and FIFO overflow under Wi-Fi/MQTT
load before relying on this architecture. Radio initialization, reset,
register access, FIFO management and the Mirtek protocol belong in separate
Berry scripts and are not implemented by this SPI module.

## Tests

From the repository root:

```sh
python3 tests/berry_spi/run.py
python3 tests/berry_spi/run.py --disabled
```

This builds the bundled real Berry VM in a temporary directory and links the
actual native binding against fake SPI/GPIO. It checks byte exchange,
options and buffer validation, duplicate CS claims, timeout cleanup and
micros rollover, close/reopen, GC and VM deletion/recreation. It requires
Python 3 and C/C++ compilers; it never accesses attached devices.

A firmware build validates ESP32 integration. CC1101 register transfers,
timeout cleanup, VM restart and GDO0/Counter were also checked on hardware;
see [HARDWARE_TEST.md](HARDWARE_TEST.md). The separate
[Mirtek Berry example](../mirtek/README.md) implements and documents real
CC1101 packet reception. Full power cycling and shared-bus operation remain
to be tested.
