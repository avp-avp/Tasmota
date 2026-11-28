// Run the actual binding against the real Berry VM and a fake SPI peripheral.
#include <cstdio>
#include <cstdlib>
#include <SPI.h>
#include <berry.h>
#define USE_BERRY
#define MAX_GPIO_PIN 40
#define SPI_MOSI_MISO 3
#define BGPIO(x) ((x) >> 5)
enum { GPIO_NONE, GPIO_OUTPUT_HI, GPIO_INPUT, GPIO_SPI_CLK, GPIO_SPI_MISO, GPIO_SPI_MOSI };
struct { int spi_enabled = SPI_MOSI_MISO; } TasmotaGlobal;
SPIClass SPI;
static int Pin(int role) { return role == GPIO_SPI_CLK ? 18 : role == GPIO_SPI_MISO ? 19 : 23; }
static bool FlashPin(int pin) { return pin >= 6 && pin <= 11; }
static uint32_t GetPin(int pin) { return (pin == 5 ? GPIO_OUTPUT_HI : pin == 4 ? GPIO_INPUT : GPIO_NONE) << 5; }
#include "xdrv_52_3_berry_spi.ino"

static void run(bvm *vm, const char *code, const char *error = nullptr) {
  const int top = be_top(vm);
  const int result = be_dostring(vm, code);
  if ((!error && result) || (error && (!result || strcmp(be_tostring(vm, -2), error)))) {
    fprintf(stderr, "FAILED: %s\nexpected: %s; actual: %s %s\n", code,
            error ? error : "success", result ? be_tostring(vm, -2) : "success",
            result ? be_tostring(vm, -1) : "");
    exit(1);
  }
  be_pop(vm, be_top(vm) - top);
  assert(!SPI.locked);
}
int main() {
  bvm *vm = be_vm_new();
  if (getenv("BERRY_SPI_TEST_MIRTEK")) {
    run(vm, "var tasmota=nil import cc1101 import mirtek import mirtek_star_test assert(type(cc1101)=='class') assert(type(mirtek)=='class') assert(type(mirtek_star_test)=='string')");
    puts("PASS: Mirtek Star codec and Berry driver compilation");
  }
#ifndef USE_BERRY_SPI
  run(vm, "import spi", "import_error");
  be_vm_delete(vm);
  puts("PASS: spi is unavailable without USE_BERRY_SPI");
#else
  run(vm, "import spi var d = spi.device({'cs':5, 'ready_pin':19})");
  assert(SPI.begin_count == 1 && SPI.pins[5] == HIGH);
  run(vm, "assert(d.transfer(bytes('C100')) == bytes('64A5'))");
  assert(SPI.settings.hz == 1000000 && SPI.settings.mode == 0 && SPI.settings.order == MSBFIRST);
  assert(SPI.pins[5] == HIGH);
  run(vm, "var full=bytes() full.resize(256) var saved=full.copy() var reply=d.transfer(full) assert(size(reply)==256) assert(reply[255]==0xA5) assert(full==saved)");
  const int transfers = SPI.transfers;
  run(vm, "assert(size(d.transfer(bytes())) == 0)");
  assert(SPI.transfers == transfers);
  run(vm, "spi.device({'cs':5})", "configuration_error");
  run(vm, "d.init({'cs':5})", "value_error");
  run(vm, "d.transfer('C100')", "type_error");
  run(vm, "var b=bytes() b.resize(257) d.transfer(b)", "value_error");
  SPI.miso = 1;
  SPI.tick = UINT32_MAX - 1000;  // micros() rollover during timeout
  run(vm, "d.transfer(bytes('C100'))", "timeout_error");
  assert(SPI.pins[5] == HIGH && SPI.transfers == transfers);
  SPI.miso = 0;
  run(vm, "assert(d.transfer(bytes('00')) == bytes('A5'))");
  run(vm, "d.close() d.close()");
  run(vm, "d.transfer(bytes('00'))", "io_error");
  run(vm, "var e=spi.device({'cs':5, 'mode':3, 'hz':4000000, 'lsb_first':true}) e.transfer(bytes('00'))");
  assert(SPI.begin_count == 1 && SPI.settings.mode == 3 && SPI.settings.order == LSBFIRST);
  run(vm, "e.close()");
  run(vm, "spi.device({'cs':5, 'mode':4})", "value_error");
  run(vm, "spi.device({'cs':5, 'bus':2})", "value_error");
  run(vm, "spi.device({'cs':5, 'hz':0})", "value_error");
  run(vm, "spi.device({'cs':5, 'ready_timeout_us':10001})", "value_error");
  run(vm, "spi.device({'cs':5, 'ready_level':2})", "value_error");
  run(vm, "spi.device({'cs':5, 'ready_pin':5})", "configuration_error");
  run(vm, "spi.device({'cs':5, 'ready_pin':23})", "configuration_error");
  run(vm, "spi.device({'cs':19})", "configuration_error");
  run(vm, "spi.device({'cs':6})", "configuration_error");
  run(vm, "spi.device({'cs':34})", "configuration_error");
  run(vm, "spi.device({'cs':5, 'mode':'0'})", "type_error");
  run(vm, "spi.device({'cs':5, 'lsb_first':1})", "type_error");
  run(vm, "spi.device(nil)", "type_error");
  TasmotaGlobal.spi_enabled = 0;
  run(vm, "spi.device({'cs':5})", "configuration_error");
  TasmotaGlobal.spi_enabled = SPI_MOSI_MISO;
  SPI.started = false; SPI.fail_begin = true;
  run(vm, "spi.device({'cs':5})", "io_error");
  SPI.fail_begin = false;
  run(vm, "var f=spi.device({'cs':5, 'ready_pin':4, 'ready_level':1})");
  SPI.miso = 1;
  run(vm, "f.transfer(bytes('00')) f=nil import gc gc.collect()");
  assert(berry_spi_devices == nullptr);
  run(vm, "var g=spi.device({'cs':5})");
  be_vm_delete(vm);  // BrRestart deletes the VM
  assert(berry_spi_devices == nullptr && SPI.pins[5] == HIGH);
  vm = be_vm_new();
  run(vm, "import spi var d=spi.device({'cs':5}) d.close()");
  be_vm_delete(vm);
  puts("PASS: Berry SPI transactions, validation, timeout cleanup, ownership, GC and VM restart");
#endif
}
