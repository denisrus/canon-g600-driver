Non AirPrint Canon G600 Series macOS driver.
When printing with AirPrint you won't get maximum image quality from G600 series printers. 
Printing from Windows allows you to choose maximum image quality - Custom 1 for Photo Paper Plus Glossy II, while AirPrint's "Best" quality equals to Custom 2 in Windows driver, resulting in much worse image quality and more visible raster dots.
AirPrint won't allow you to use ColorSync color profiles and always has image processing of some degree.

I wanted to solve this issue and vibecoded native driver like Canon PRO-200s macOS driver but for G600 series.

Driver successfully does the following:
1. Prints images with different paper setting
2. Prints borderless images
3. Work with USB and LAN connected printer
4. Queries remaining ink and maintenance cartridge capacity
5. Performs Nozzle Check from integrated printer utility
6. Displays status in mac print monitoring

Driver has integrated Printer Utility capable of all that Windows driver utility can do, but I only checked Nozzle Test Print, because i don't want to waste my ink, try it if you want and report if cleaning and other function work on real hardware :)

If you don't like it or you don't like how I wrote it - just don't use it, I don't care.
Open issues if something doesn't work, I may fix it, maybe not.

Everything is provided AS IS.
