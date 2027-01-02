/*
 * What the plug-in says, each line with the process it is from, and who called.
 *
 * SPDX-License-Identifier: MIT
 */
#include "plugin.h"

/* --- printing ----------------------------------------------------------------------------------------------- */

/* To the console, as one write: the window server's lines -- the client this plug-in is for -- reached no log while
 * they went to stdout, and a job of Apple's own stock list has no stderr on the console either (stockjobs.py without
 * --console leaves it /dev/null). So the line goes to /dev/console, unless stderr is the console already. One write
 * keeps two threads' lines from interleaving. Flushed every time for the same reason as before: the processes that
 * reach a refusal are the ones that then abort, and a line not written dies with them. */
void
hm_print(const char *fmt, ...)
{
	static char who[96];
	char line[1024];
	va_list ap;
	int n;

	if (who[0] == '\0') {
		snprintf(who, sizeof(who), "Gpu[%s %d]", getprogname(), getpid());
	}
	n = snprintf(line, sizeof(line), "%s: ", who);
	va_start(ap, fmt);
	if (vsnprintf(line + n, sizeof(line) - (size_t)n, fmt, ap) >= (int)(sizeof(line) - (size_t)n)) {
		line[sizeof(line) - 2] = '\n';   /* (cut: the line still ends where a line ends) */
	}
	va_end(ap);
	{
		static int console_fd = -2;
		int fd = 2;

		if (console_fd == -2) {
			console_fd = open("/dev/console", O_WRONLY | O_NOCTTY);
		}
		if (console_fd >= 0) {
			struct stat err, con;

			fd = console_fd;
			if (fstat(2, &err) == 0 && fstat(console_fd, &con) == 0 && S_ISCHR(err.st_mode) && err.st_rdev == con.st_rdev) {
				fd = 2;     /* (stderr is the console itself: said once) */
			}
		}
		(void)!write(fd, line, strlen(line));
	}
}

/*
 * Who sent the selector. backtrace(3) gives the frames; the ones inside this image, libobjc and CoreFoundation (the
 * forwarding machinery itself) are skipped, and the first frame beyond them is named by image and address, the
 * address also unslid (the shared cache's load address taken off), because every measurement of Metal on this port
 * is written in the cache's own addresses.
 */
void
hm_caller(char *out, size_t size)
{
	void *frames[16];
	int n = backtrace(frames, (int)(sizeof(frames) / sizeof(frames[0])));

	for (int i = 1; i < n; i++) {
		Dl_info info;
		const char *image;
		intptr_t slide = 0;

		if (dladdr(frames[i], &info) == 0 || info.dli_fname == NULL) {
			continue;
		}
		image = strrchr(info.dli_fname, '/');
		image = image != NULL ? image + 1 : info.dli_fname;
		if (strcmp(image, "Gpu") == 0 || strcmp(image, "libobjc.A.dylib") == 0 ||
		    strcmp(image, "CoreFoundation") == 0 || strcmp(image, "Foundation") == 0) {
			continue;
		}
		for (uint32_t k = 0; k < _dyld_image_count(); k++) {
			if ((const void *)_dyld_get_image_header(k) == info.dli_fbase) {
				slide = _dyld_get_image_vmaddr_slide(k);
				break;
			}
		}
		snprintf(out, size, "%s%s%s at %#lx (unslid %#lx)", image, info.dli_sname != NULL ? " " : "",
			 info.dli_sname != NULL ? info.dli_sname : "", (unsigned long)(uintptr_t)frames[i],
			 (unsigned long)((uintptr_t)frames[i] - (uintptr_t)slide));
		return;
	}
	snprintf(out, size, "(no frame outside the metal among %d)", n);
}

/* what, then the images and offsets of the calls that led here: for finding whose object a refusal or a free is */
void
hm_print_callers(const char *what)
{
	void *frames[12];
	int n = backtrace(frames, 12);
	char line[1024];
	size_t at = (size_t)snprintf(line, sizeof(line), "%s", what);

	for (int i = 2; i < n && at < sizeof(line) - 64; i++) {
		Dl_info info;
		if (dladdr(frames[i], &info) != 0 && info.dli_fname != NULL) {
			const char *base = strrchr(info.dli_fname, '/');
			at += (size_t)snprintf(line + at, sizeof(line) - at, " %s+%#lx", base != NULL ? base + 1 : info.dli_fname,
					       (unsigned long)((uintptr_t)frames[i] - (uintptr_t)info.dli_fbase));
		}
	}
	hm_print("%s\n", line);
}
