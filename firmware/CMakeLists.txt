cmake_minimum_required(VERSION 3.20.0)

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(hidphone_board)

target_sources(app PRIVATE
  src/main.c
  src/hid.c
  src/actions.c
  src/keys.c
  src/cmd.c
  src/serial_link.c
  src/system.c
)
