# Host tests of the firmware sources that need no hardware. Run through `make test` at the top.
BUILD ?= ../../../build/host
SRC   := ../../src
CC    ?= cc
CFLAGS := -std=gnu11 -g -Wall -Wextra -Werror -Wno-missing-field-initializers \
	-fsanitize=address,undefined -fno-sanitize-recover=undefined -Istubs -I$(SRC)

HEADERS := $(wildcard *.h $(SRC)/*.h stubs/zephyr/*.h stubs/zephyr/sys/*.h)
# The _rel programs test the relative pointer build of the same sources.
TESTS   := $(addprefix $(BUILD)/test_,keys cmd cmd_rel actions actions_rel)

.PHONY: test
test: $(TESTS)
	@for t in $(TESTS); do $$t || exit 1; done

$(BUILD)/test_keys: test_keys.c $(SRC)/keys.c
$(BUILD)/test_cmd $(BUILD)/test_cmd_rel: test_cmd.c $(SRC)/cmd.c
$(BUILD)/test_actions $(BUILD)/test_actions_rel: test_actions.c $(SRC)/actions.c $(SRC)/keys.c
$(BUILD)/test_%_rel: CFLAGS += -DCONFIG_APP_POINTER_RELATIVE

$(TESTS): $(HEADERS)
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) -o $@ $(filter %.c,$^)
