/* IOKit printer-interface access, following the Mac Canon transport's
 * descriptor/endpoint discovery pattern: matching the addressed G600, selecting
 * its IPP alternate setting and claiming the bulk pipes. */

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "usb-connection.h"

#define CANON_VENDOR_ID 0x04a9

#define G600_PRODUCT_ID 0x18d5

/* Reads an integer property of `object` or one of its parents; 0 when absent. */
static uint32_t registry_number(io_registry_entry_t object, const char* name) {
  CFStringRef key = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
  CFTypeRef value = IORegistryEntrySearchCFProperty(object, kIOServicePlane, key, NULL,
                                                    kIORegistryIterateRecursively | kIORegistryIterateParents);
  CFRelease(key);
  int64_t result = 0;
  if (value) {
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
      CFNumberGetValue(value, kCFNumberSInt64Type, &result);
    }
    CFRelease(value);
  }
  return (uint32_t)result;
}

static int serial_matches(io_service_t service, const char* expected) {
  CFTypeRef value = IORegistryEntrySearchCFProperty(service, kIOServicePlane, CFSTR("USB Serial Number"), NULL,
                                                    kIORegistryIterateRecursively | kIORegistryIterateParents);
  char serial[256] = {0};
  int matches = value && CFGetTypeID(value) == CFStringGetTypeID() &&
                CFStringGetCString(value, serial, sizeof(serial), kCFStringEncodingUTF8) && !strcmp(serial, expected);
  if (value) {
    CFRelease(value);
  }
  return matches;
}

/* Whether the interface belongs to a G600 and to the device the address selects. */
static int matches_address(io_service_t service, const G680USBAddress* address) {
  if (registry_number(service, "idVendor") != CANON_VENDOR_ID ||
      registry_number(service, "idProduct") != G600_PRODUCT_ID) {
    return 0;
  }
  if (address->location && registry_number(service, "locationID") != address->location) {
    return 0;
  }
  return !*address->serial || serial_matches(service, address->serial);
}

/* Opens a device user client for the interface's device, or returns NULL. */
static IOUSBDeviceInterface** device_of_interface(IOUSBInterfaceInterface942** interface) {
  io_service_t device = 0;
  if ((*interface)->GetDevice(interface, &device) != kIOReturnSuccess) {
    return NULL;
  }
  IOCFPlugInInterface** plugin = NULL;
  SInt32 score = 0;
  IOReturn result =
      IOCreatePlugInInterfaceForService(device, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugin, &score);
  /* GetDevice returns a borrowed service owned by the interface. Releasing
   * it invalidates later SetAlternateInterface calls (kIOReturnNoDevice). */
  if (result != kIOReturnSuccess) {
    return NULL;
  }
  IOUSBDeviceInterface** usb = NULL;
  HRESULT queried = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), (LPVOID*)&usb);
  (*plugin)->Release(plugin);
  return queried ? NULL : usb;
}

/* FindNextAltInterface returns NULL on this Mac even for advertised alternates.
 * Read the device's complete cached active configuration instead. No device
 * open, SET_CONFIGURATION or vendor command is needed for this lookup. */
static int ipp_alternate(IOUSBInterfaceInterface942** interface, io_service_t service, UInt8* alternate) {
  IOUSBDeviceInterface** usb = device_of_interface(interface);
  if (!usb) {
    return 0;
  }
  UInt8 count = 0;
  int found = 0;
  if ((*usb)->GetNumberOfConfigurations(usb, &count) != kIOReturnSuccess) {
    count = 0;
  }
  uint32_t active = registry_number(service, "bConfigurationValue");
  for (unsigned i = 0; i < count && !found; i++) {
    IOUSBConfigurationDescriptorPtr config = NULL;
    if ((*usb)->GetConfigurationDescriptorPtr(usb, i, &config) != kIOReturnSuccess || !config ||
        config->bConfigurationValue != active) {
      continue;
    }
    found = g680_usb_ipp_alternate((const unsigned char*)config, OSSwapLittleToHostInt16(config->wTotalLength),
                                   registry_number(service, "bInterfaceNumber"), alternate);
  }
  (*usb)->Release(usb);
  return found;
}

/* Finds the bulk-in and bulk-out pipes of the open interface. Returns nonzero when both exist. */
static int find_bulk_pipes(IOUSBInterfaceInterface942** interface, UInt8* input, UInt8* output) {
  UInt8 endpoints = 0;
  *input = *output = 0;
  if ((*interface)->GetNumEndpoints(interface, &endpoints) != kIOReturnSuccess) {
    return 0;
  }
  for (unsigned pipe = 1; pipe <= endpoints; pipe++) {
    UInt8 direction, number, type, interval;
    UInt16 packet;
    if ((*interface)->GetPipeProperties(interface, pipe, &direction, &number, &type, &packet, &interval) !=
            kIOReturnSuccess ||
        type != kUSBBulk) {
      continue;
    }
    if (direction == kUSBIn) {
      *input = pipe;
    } else if (direction == kUSBOut) {
      *output = pipe;
    }
  }
  return *input && *output;
}

/* Creates an interface user client for `service`, or returns NULL. */
static IOUSBInterfaceInterface942** interface_for_service(io_service_t service) {
  IOCFPlugInInterface** plugin = NULL;
  SInt32 score = 0;
  if (IOCreatePlugInInterfaceForService(service, kIOUSBInterfaceUserClientTypeID, kIOCFPlugInInterfaceID, &plugin,
                                        &score) != KERN_SUCCESS) {
    return NULL;
  }
  IOUSBInterfaceInterface942** interface = NULL;
  HRESULT result =
      (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID942), (LPVOID*)&interface);
  (*plugin)->Release(plugin);
  return result ? NULL : interface;
}

/* Selects `alternate` on the open interface, reporting the setting to restore in `*original`. */
static int select_alternate(IOUSBInterfaceInterface942** interface, UInt8 alternate, UInt8* original) {
  if ((*interface)->GetAlternateSetting(interface, original) != kIOReturnSuccess) {
    return 0;
  }
  return alternate == *original || (*interface)->SetAlternateInterface(interface, alternate) == kIOReturnSuccess;
}

static void close_interface(IOUSBInterfaceInterface942** interface) {
  (*interface)->USBInterfaceClose(interface);
  (*interface)->Release(interface);
}

/* Tries to claim `service` as the printer's IPP-over-USB interface. Returns a connection that owns the
 * open interface, or NULL after restoring and releasing everything it touched. */
static G680USBConnection* claim_ipp_interface(io_service_t service) {
  IOUSBInterfaceInterface942** interface = interface_for_service(service);
  if (!interface) {
    return NULL;
  }
  UInt8 alternate = 0, original = 0;
  if (!ipp_alternate(interface, service, &alternate) || (*interface)->USBInterfaceOpen(interface) != kIOReturnSuccess) {
    (*interface)->Release(interface);
    return NULL;
  }
  if (!select_alternate(interface, alternate, &original)) {
    close_interface(interface);
    return NULL;
  }
  UInt8 input, output;
  G680USBConnection* connection = find_bulk_pipes(interface, &input, &output) ? calloc(1, sizeof(*connection)) : NULL;
  if (!connection) {
    if (alternate != original) {
      (*interface)->SetAlternateInterface(interface, original);
    }
    close_interface(interface);
    return NULL;
  }
  connection->interface = interface;
  connection->input = input;
  connection->output = output;
  connection->original_alternate = original;
  connection->selected_alternate = alternate;
  return connection;
}

/* The interfaces that match an address, and the physical devices they belong to. */
typedef struct {
  io_service_t services[64];
  size_t service_count;
  uint32_t locations[32];
  size_t device_count;
} MatchingInterfaces;

static void add_device_location(MatchingInterfaces* matches, uint32_t location) {
  for (size_t i = 0; i < matches->device_count; i++) {
    if (matches->locations[i] == location) {
      return;
    }
  }
  if (matches->device_count < 32) {
    matches->locations[matches->device_count++] = location;
  }
}

/* Collects the matching G600 interfaces. Returns 0 when USB interfaces cannot be enumerated. */
static int collect_interfaces(const G680USBAddress* address, MatchingInterfaces* matches) {
  io_iterator_t iterator = 0;
  if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBInterface"), &iterator) !=
      KERN_SUCCESS) {
    return 0;
  }
  io_service_t service;
  while ((service = IOIteratorNext(iterator))) {
    /* Registry properties describe only the current alternate setting.
     * G600 interfaces 2/3 start as vendor class and advertise IPP at alt 1.
     * Inspect their descriptors later, before opening any interface. */
    if (matches_address(service, address)) {
      add_device_location(matches, registry_number(service, "locationID"));
      if (matches->service_count < 64) {
        matches->services[matches->service_count++] = service;
        continue;
      }
    }
    IOObjectRelease(service);
  }
  IOObjectRelease(iterator);
  return 1;
}

G680USBConnection* g680_usb_open(const char* uri, char* error, size_t capacity) {
  G680USBAddress address;
  if (!g680_usb_address(uri, &address)) {
    snprintf(error, capacity, "Invalid G600 series USB address.");
    return NULL;
  }
  MatchingInterfaces matches = {0};
  if (!collect_interfaces(&address, &matches)) {
    snprintf(error, capacity, "USB interfaces could not be enumerated.");
    return NULL;
  }
  G680USBConnection* connection = NULL;
  /* An address without a serial/location is only safe for one physical G600. */
  if (matches.device_count > 1 && !*address.serial && !address.location) {
    snprintf(error, capacity,
             "More than one G600 is connected. Select a USB address with a "
             "serial number or location.");
  } else {
    snprintf(error, capacity,
             "USB control is unavailable. Connect and power on the G680; "
             "finish other USB operations and retry.");
    for (size_t i = 0; i < matches.service_count && !connection; i++) {
      connection = claim_ipp_interface(matches.services[i]);
    }
  }
  for (size_t i = 0; i < matches.service_count; i++) {
    IOObjectRelease(matches.services[i]);
  }
  return connection;
}

void g680_usb_close(G680USBConnection* connection) {
  if (!connection) {
    return;
  }
  if (connection->interface) {
    if (connection->selected_alternate != connection->original_alternate) {
      (*connection->interface)->SetAlternateInterface(connection->interface, connection->original_alternate);
    }
    close_interface(connection->interface);
  }
  free(connection);
}
