# Host tests of the firmware sources that need no hardware. Run through `make test` at the top.
BUILD ?= ../../../build/host
SRC   := ../../src
CC    ?= cc
CFLAGS := -std=gnu11 -g -Wall -Wextra -Werror -Wno-missing-field-initializers \
	-fsanitize=address,undefined -fno-sanitize-recover=undefined -Istubs -I$(SRC)

HEADERS := $(wildcard *.h $(SRC)/*.h stubs/zephyr/*.h stubs/zephyr/sys/*.h)
# The _rel and _touch programs test the relative pointer and the touch screen builds of the same sources.
TESTS   := $(addprefix $(BUILD)/test_,keys cmd cmd_rel cmd_touch actions actions_rel actions_touch line reply_ring status)

.PHONY: test
test: $(TESTS)
	@for t in $(TESTS); do $$t || exit 1; done

$(BUILD)/test_keys: test_keys.c $(SRC)/keys.c
$(BUILD)/test_cmd $(BUILD)/test_cmd_rel $(BUILD)/test_cmd_touch: test_cmd.c $(SRC)/cmd.c $(SRC)/reply_ring.c
$(BUILD)/test_actions $(BUILD)/test_actions_rel $(BUILD)/test_actions_touch: test_actions.c $(SRC)/actions.c $(SRC)/keys.c
$(BUILD)/test_line: test_line.c $(SRC)/line.c
$(BUILD)/test_reply_ring: test_reply_ring.c $(SRC)/reply_ring.c
$(BUILD)/test_status: test_status.c $(SRC)/status.c
$(BUILD)/test_%_rel: CFLAGS += -DCONFIG_APP_POINTER_RELATIVE
$(BUILD)/test_%_touch: CFLAGS += -DCONFIG_APP_POINTER_TOUCH

$(TESTS): $(HEADERS)
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) -o $@ $(filter %.c,$^)
