# Driver verification

Run commands from the repository root on macOS. The Python checks are standalone scripts. For a project-layout change, start with the source checks. For a driver change, build once and run the groups that exercise the affected components.

## Source checks

These checks use repository inputs and macOS tools. The installer test runs the preinstall and postinstall scripts against temporary directories and mocked system commands. The style check uses the Xcode toolchain.

```sh
python3 tests/xcode_projects.py
python3 scripts/generate_driver.py --check
python3 tests/capability_generation.py
python3 tests/installer.py
python3 scripts/format_code.py --check
```

After changing capability rules, quality data or the version, regenerate with `python3 scripts/generate_driver.py` and review the generated PPD, header and JSON together.

## Build and check the print pipeline

Use Xcode with the macOS SDK on Apple Silicon. The shell build copies the driver and test helpers into `build/`. The raster tests use macOS Quartz, ColorSync and CUPS. Run the pipeline test before the CUPS chain check because it creates `build/pipeline-fixture.pdf`.

```sh
sh scripts/build.sh
python3 tests/cups_pipeline.py
python3 tests/cups_chain.py
python3 tests/controls.py
python3 tests/precision.py
python3 tests/profiling.py
```

For borderless geometry and binding margins, use a Python environment with NumPy.

```sh
python3 tests/borderless.py
python3 tests/stapling.py
```

## Print panels and utility

Run these in a graphical macOS session. They exercise the built panel bundle and the utility's offline preview with AppKit.

```sh
build/print-panels-test build/G680PrintPanels.bundle build/G680Native.ppd
sh scripts/test-utility.sh
```

## Transport and device fixtures

These tests use simulated USB interfaces or sockets on localhost. They cover settings, maintenance commands, supply levels, registration, job status and delivery without a physical printer. The socket-backend test takes a file argument. The example builds a small PRN for it. Allow at least a minute for the backpressure test, which pauses its receiver for 55 seconds.

```sh
python3 tests/device_settings.py
python3 tests/utility_protocol.py
python3 tests/supplies.py
python3 tests/auto_setup.py
python3 tests/usb.py
python3 tests/usb_status.py
build/raster-fixture generate 1 > build/loopback-fixture.ras
PPD=resources/G680Native.ppd build/g680-raster 1 user title 1 "" build/loopback-fixture.ras > build/loopback-fixture.prn
python3 tests/network_loopback.py build/loopback-fixture.prn
python3 tests/backpressure.py
```

## Package and CUPS integration

Build the Release installer and check its expanded payload, signatures, permissions and installer hooks. These two commands leave the package in `build/` for inspection.

```sh
sh scripts/package.sh
python3 tests/package_integrity.py
```

The following integration tests use the system CUPS scheduler. The Wi-Fi quality test needs the installed driver, `/etc/cups/ppd/Canon_G600_series_WiFi.ppd`, the fixture from `tests/cups_pipeline.py`, and permission to administer queues. The supply test uses the freshly built command filter and requires root execution to stage it. Each creates and removes its own queue pointed at a localhost receiver.

```sh
python3 tests/wifi_quality.py --installed --cups
sudo python3 tests/system_ipp_supplies.py
```

