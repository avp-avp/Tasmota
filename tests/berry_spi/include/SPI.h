#pragma once
#include <cstdint>
#include <cstring>
#include <cassert>
#define HIGH 1
#define LOW 0
#define OUTPUT 1
#define MSBFIRST 1
#define LSBFIRST 0
struct SPISettings {
  uint32_t hz;
  uint8_t order, mode;
  SPISettings(uint32_t h, uint8_t o, uint8_t m) : hz(h), order(o), mode(m) {}
};
struct SPIClass {
  bool started = false, locked = false, fail_begin = false;
  int begin_count = 0, transfers = 0, miso = 0;
  uint32_t tick = 0;
  int pins[40] = {};
  SPISettings settings{0,0,0};
  void *bus() { return started ? this : nullptr; }
  bool begin(int clk, int mi, int mo, int cs) {
    assert(clk == 18 && mi == 19 && mo == 23 && cs == -1);
    begin_count++;
    return started = !fail_begin;
  }
  void beginTransaction(SPISettings s) { assert(!locked); locked = true; settings = s; }
  void endTransaction() { assert(locked); locked = false; }
  void transferBytes(const uint8_t *tx, uint8_t *rx, uint32_t n) {
    assert(locked && pins[5] == LOW);
    transfers++;
    for (uint32_t i=0; i<n; i++) { rx[i] = tx[i] ^ 0xA5; }
  }
};
extern SPIClass SPI;
inline void digitalWrite(int pin, int value) { SPI.pins[pin] = value; }
inline int digitalRead(int) { return SPI.miso; }
inline void pinMode(int, int) {}
inline uint32_t micros() { return SPI.tick++; }
