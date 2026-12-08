cmake_minimum_required(VERSION 3.20.0)

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(hidphone_board)

target_sources(app PRIVATE
  src/main.c
  src/hid.c
  src/actions.c
  src/keys.c
  src/cmd.c
  src/cmd_queue.c
  src/line.c
  src/reply_ring.c
  src/serial_link.c
  src/ble_link.c
  src/status.c
  src/system.c
  src/watchdog.c
)
