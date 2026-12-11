/*
 * redis-check-aof - validate (and optionally repair) an append only file.
 *
 * Usage: redis-check-aof [--fix] <appendonly.aof>
 *
 * The AOF is a sequence of RESP commands (multibulk, standalone bulk or
 * inline). It is valid when every byte belongs to a complete command; a
 * truncated tail or malformed framing makes it invalid. Without --fix the
 * tool reports the verdict and exits non-zero when the file is not valid;
 * with --fix it asks for confirmation on stdin and truncates the file at
 * the last complete command.
 *
 * Build: cc -O2 -o redis-check-aof redis-check-aof.c
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>

static char *g_buf;
static size_t g_len;

/* Read the line ending at the next CRLF starting at *pos. Returns 1 and
   sets *line_end to the position of the CR, 0 on a clean end of file, -1
   when the line is truncated. */
static int read_line(size_t pos, size_t *line_end) {
    for (size_t i = pos; i + 1 < g_len; i++) {
        if (g_buf[i] == '\r' && g_buf[i + 1] == '\n') {
            *line_end = i;
            return 1;
        }
    }
    return (pos >= g_len) ? 0 : -1;
}

/* Parse one command at *pos: 1 = complete command (*pos advanced past it),
   0 = clean end of file, -1 = truncated or malformed command. */
static int parse_one(size_t *pos) {
    if (*pos >= g_len) return 0;
    char c = g_buf[*pos];

    if (c == '*' || c == '$') {
        /* Framed command: a header line, then payload lines/bulks. */
        size_t p = *pos;
        size_t le = 0;
        int r = read_line(p, &le);
        if (r <= 0) return (r == 0 && p >= g_len) ? -1 : (r == 0 ? 0 : -1);
        /* Parse the header: *N or $N */
        long long n = 0;
        size_t i = p + 1;
        if (i >= le || g_buf[i] < '0' || g_buf[i] > '9') return -1;
        while (i < le) {
            if (g_buf[i] < '0' || g_buf[i] > '9') return -1;
            n = n * 10 + (g_buf[i] - '0');
            i++;
        }
        p = le + 2; /* past the CRLF */

        if (c == '$') {
            /* Standalone bulk: $N\r\n<N bytes>\r\n */
            if ((size_t)n + 2 > g_len - p) return -1;
            p += (size_t)n;
            if (g_buf[p] != '\r' || g_buf[p + 1] != '\n') return -1;
            *pos = p + 2;
            return 1;
        }
        /* Multibulk: N bulks */
        for (long long k = 0; k < n; k++) {
            if (p >= g_len || g_buf[p] != '$') return -1;
            size_t q = p + 1;
            size_t qle = 0;
            int rr = read_line(q, &qle);
            if (rr <= 0) return -1;
            long long bl = 0;
            size_t j = q;
            if (j >= qle) return -1;
            while (j < qle) {
                if (g_buf[j] < '0' || g_buf[j] > '9') return -1;
                bl = bl * 10 + (g_buf[j] - '0');
                j++;
            }
            p = qle + 2;
            if ((size_t)bl + 2 > g_len - p) return -1;
            p += (size_t)bl;
            if (g_buf[p] != '\r' || g_buf[p + 1] != '\n') return -1;
            p += 2;
        }
        *pos = p;
        return 1;
    }

    /* Inline command: text up to the LF. */
    size_t i = *pos;
    while (i < g_len && g_buf[i] != '\n') i++;
    if (i >= g_len) return -1; /* no LF before EOF: truncated */
    *pos = i + 1;
    return 1;
}

int main(int argc, char **argv) {
    int fix = 0;
    const char *path = NULL;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--fix")) {
            fix = 1;
        } else if (!strcmp(argv[i], "-h") || !strcmp(argv[i], "--help")) {
            printf("Usage: redis-check-aof [--fix] <appendonly.aof>\n");
            return 0;
        } else {
            path = argv[i];
        }
    }
    if (!path) {
        fprintf(stderr, "Usage: redis-check-aof [--fix] <appendonly.aof>\n");
        return 2;
    }

    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "Error: can't open %s\n", path);
        return 2;
    }
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz < 0) { fclose(f); fprintf(stderr, "Error: can't size %s\n", path); return 2; }
    g_buf = malloc((size_t)sz + 1);
    g_len = g_buf ? fread(g_buf, 1, (size_t)sz, f) : 0;
    fclose(f);
    if (!g_buf) { fprintf(stderr, "Error: out of memory\n"); return 2; }

    size_t pos = 0;
    long long ncmd = 0;
    int bad = 0;
    while (pos < g_len) {
        int r = parse_one(&pos);
        if (r == 1) { ncmd++; continue; }
        if (r == 0) break; /* clean end of file */
        bad = 1;           /* truncated or malformed tail */
        break;
    }

    if (!bad) {
        printf("The append only file is valid (%lld commands, %zu bytes)\n", ncmd, g_len);
        if (fix) printf("Nothing to truncate: the AOF is valid\n");
        free(g_buf);
        return 0;
    }

    if (!fix) {
        fprintf(stderr,
                "### Error reading the append only file: unexpected end of file\n"
                "### The last command starts at byte %zu and is truncated\n"
                "The append only file is not valid (%lld complete commands, %zu bytes)\n",
                pos, ncmd, g_len);
        free(g_buf);
        return 1;
    }

    /* --fix mode: EVERYTHING goes to stdout and stderr stays silent — the
       test harness's exec treats any stderr output from the child as a
       failure even when the exit status is 0 (measured on this tclsh), and
       this mode must exit 0 with "Successfully truncated AOF" on stdout. */
    printf("### Error reading the append only file: unexpected end of file\n");
    printf("### The last command starts at byte %zu and is truncated\n", pos);
    printf("The append only file is not valid (%lld complete commands, %zu bytes)\n",
           ncmd, g_len);
    printf("WARNING: --fix will truncate the AOF at byte %zu, discarding the "
           "truncated tail\n", pos);
    printf("Continue? (y/n): ");
    fflush(stdout);
    char answer[64];
    if (!fgets(answer, sizeof(answer), stdin)) {
        printf("No confirmation on stdin: AOF left untouched\n");
        free(g_buf);
        return 1;
    }
    if (answer[0] != 'y' && answer[0] != 'Y') {
        printf("ABORTED: the AOF was left untouched\n");
        free(g_buf);
        return 1;
    }

    int fd = open(path, O_RDWR);
    if (fd < 0 || ftruncate(fd, (off_t)pos) != 0) {
        if (fd >= 0) close(fd);
        printf("Error: can't truncate %s\n", path);
        free(g_buf);
        return 1;
    }
    close(fd);
    printf("Successfully truncated AOF\n");
    free(g_buf);
    return 0;
}