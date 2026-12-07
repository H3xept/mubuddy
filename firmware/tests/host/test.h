/* A minimal check harness: a failed check prints its place, and the test program exits with 1. */
#pragma once

#include <stdio.h>
#include <string.h>

static int test_failures;

#define CHECK(cond)                                                                                \
	do {                                                                                       \
		if (!(cond)) {                                                                     \
			printf("%s:%d: %s: not true: %s\n", __FILE__, __LINE__, __func__, #cond);  \
			test_failures++;                                                           \
		}                                                                                  \
	} while (0)

#define CHECK_INT(actual, expected)                                                                \
	do {                                                                                       \
		long long a_ = (actual), e_ = (expected);                                          \
		if (a_ != e_) {                                                                    \
			printf("%s:%d: %s: %s is %lld, expected %lld\n", __FILE__, __LINE__,       \
			       __func__, #actual, a_, e_);                                         \
			test_failures++;                                                           \
		}                                                                                  \
	} while (0)

#define CHECK_STR(actual, expected)                                                                \
	do {                                                                                       \
		const char *a_ = (actual), *e_ = (expected);                                       \
		if (strcmp(a_, e_)) {                                                              \
			printf("%s:%d: %s: %s is \"%s\", expected \"%s\"\n", __FILE__, __LINE__,   \
			       __func__, #actual, a_, e_);                                         \
			test_failures++;                                                           \
		}                                                                                  \
	} while (0)

static inline int test_result(const char *name)
{
	printf("%s: %s\n", name, test_failures ? "FAILED" : "ok");
	return test_failures ? 1 : 0;
}
