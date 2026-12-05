/* Ink and maintenance cartridge levels, reported as CUPS marker attributes. */

#include <stdio.h>
#include <string.h>

#include "usb-status-internal.h"

#define INK_COUNT 6 /* Gray, black, red, cyan, magenta, yellow. */

#define SUPPLY_COUNT (INK_COUNT + 1) /* Plus the maintenance cartridge. */

#define ALL_INKS_SEEN ((1 << INK_COUNT) - 1)

#define LOW_INK_LEVEL 15

#define WASTE_ALMOST_FULL_LEVEL 80

/* Reads all six ink levels and the maintenance cartridge level. Fails on a missing or repeated ink. */
static int read_supply_levels(xmlNodePtr params, int levels[SUPPLY_COUNT]) {
  static const char* codes[] = {"GY", "BK", "R", "C", "M", "Y"};
  int seen = 0;
  xmlNodePtr markers = g680_xml_child(params, "marker_info");
  for (xmlNodePtr ink = markers ? markers->children : NULL; ink; ink = ink->next) {
    if (!g680_xml_is_element(ink, "ink")) {
      continue;
    }
    for (int i = 0; i < INK_COUNT; i++) {
      if (!g680_xml_text_equals(g680_xml_child(ink, "color"), codes[i])) {
        continue;
      }
      if ((seen & (1 << i)) || !g680_xml_integer(g680_xml_child(ink, "level"), -3, 100, &levels[i])) {
        return 0;
      }
      seen |= 1 << i;
      break;
    }
  }
  xmlNodePtr waste = g680_xml_child(g680_xml_child(params, "wasteink"), "item");
  return seen == ALL_INKS_SEEN && g680_xml_integer(g680_xml_child(waste, "level"), -3, 100, &levels[INK_COUNT]);
}

static void report_supply_levels(const int levels[SUPPLY_COUNT]) {
  fputs(
      "ATTR: marker-names=Gray,Black(BK),Red,Cyan,Magenta,Yellow,MC\n"
      "ATTR: marker-colors=#808080,#000000,#D10716,#00CFFF,#F200FF,#FFDA00,#008080\n"
      "ATTR: marker-types=ink,ink,ink,ink,ink,ink,waste-ink\n"
      "ATTR: marker-low-levels=15,15,15,15,15,15,0\n"
      "ATTR: marker-high-levels=100,100,100,100,100,100,80\n"
      "ATTR: marker-message='Levels are approximate. Maintenance cartridge shows used capacity.'\n",
      stderr);
  fprintf(stderr, "ATTR: marker-levels=%d,%d,%d,%d,%d,%d,%d\n", levels[0], levels[1], levels[2], levels[3], levels[4],
          levels[5], levels[6]);
  int low = 0, empty = 0;
  for (int i = 0; i < INK_COUNT; i++) {
    low |= levels[i] > 0 && levels[i] <= LOW_INK_LEVEL;
    empty |= levels[i] == 0;
  }
  int waste = levels[INK_COUNT];
  fprintf(stderr,
          "STATE: %cmarker-supply-low-warning\nSTATE: %cmarker-supply-empty-warning\n"
          "STATE: %cmarker-waste-almost-full-warning\nSTATE: %cmarker-waste-full-warning\n",
          low ? '+' : '-', empty ? '+' : '-', waste >= WASTE_ALMOST_FULL_LEVEL && waste < 100 ? '+' : '-',
          waste == 100 ? '+' : '-');
}

void g680_status_handle_supplies(G680USBStatus* state, xmlNodePtr params) {
  int levels[SUPPLY_COUNT];
  if (!read_supply_levels(params, levels)) {
    return;
  }
  if (state->supplies_known && !memcmp(levels, state->levels, sizeof(levels))) {
    return;
  }
  state->supplies_known = 1;
  memcpy(state->levels, levels, sizeof(levels));
  report_supply_levels(levels);
}
