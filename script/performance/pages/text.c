#include "outline.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void r6_page_line(const uint8_t *line, size_t n) { fwrite(line, 1, n, stdout); putchar('\n'); }
void r6_page_problem(const uint8_t *line, size_t n) { fwrite(line, 1, n, stderr); fputc('\n',stderr); }

int main(int argc, char **argv) {
    if (argc != 3 && argc != 5) {
        fprintf(stderr, "Usage: %s pages.sqlite row-number [expected-text replacement]\n", argv[0]);
        return 2;
    }
    char *end = NULL;
    uint64_t number = strtoull(argv[2], &end, 10);
    if (*end || !number || number > INT64_MAX || blood_thread_enter()) return 2;
    char *before = argc == 5 ? argv[3] : "";
    char *after = argc == 5 ? argv[4] : "";
    bool ok = r6_page_line_command((uint8_t *)argv[1], strlen(argv[1]), number, argc == 5,
                                   (uint8_t *)before, strlen(before), (uint8_t *)after, strlen(after));
    if (blood_last_trap_code()) return 3;
    blood_thread_leave();
    return ok ? 0 : 1;
}
