/* Job-local PDF -> Quartz RGB16 rendering with Apple's cgpdftoraster. No backend or network access. */

#ifndef G680_QUARTZ_RENDER_H
#define G680_QUARTZ_RENDER_H

#include <cups/cups.h>

/* Renders the PDF on `fd` with Quartz and returns a descriptor that streams the CUPS raster.
 * `argv` supplies the job, user, title and copies arguments. */
int g680_render_pdf(int fd, const unsigned char prefix[4], const char* ppdpath, int level, int count,
                    cups_option_t* options, char** argv);

/* Waits for the renderer after its raster stream has been consumed. */
void g680_finish_renderer(int stream);

#endif
