/* The G600-family model names. Keep in sync with `G600Series.models` in
 * transport/PrinterIdentity.swift. "G600" is last so that a search for a specific
 * regional model takes precedence over the generic family name. */
#ifndef G680_G600_MODELS_H
#define G680_G600_MODELS_H
#include <stddef.h>

static const char* const g600_models[] = {"G610", "G620", "G640", "G650", "G660",
                                          "G670", "G680", "G690", "G695", "G600"};
#define G600_MODEL_COUNT (sizeof(g600_models) / sizeof(g600_models[0]))
#endif
