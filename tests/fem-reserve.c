#include "../scripts/fem-memory.c"
#include <assert.h>

int main(void)
{
    const long reserve = 2048 * 1024, hard = 4096 * 1024;
    char swaps[] = "Filename Type Size Used Priority\n"
                   "/dev/zram0 partition 8388604 0 100\n"
                   "/var/lib/diskswap/swapfile file 16777212 403672 10\n";
    FILE *f = fmemopen(swaps, sizeof swaps - 1, "r");
    assert(f);
    long disk = file_swap_free(f);
    fclose(f);
    assert(disk == 16777212 - 403672);
    assert(!reserve_exhausted(1430256, reserve, hard, 1, disk, 0));
    assert(reserve_exhausted(1430256, reserve, hard, 0, disk, 0));
    assert(reserve_exhausted(1430256, reserve, hard, 1, 0, 0));
    assert(reserve_exhausted(1430256, reserve, hard, 1, disk, 5));
    assert(reserve_exhausted(1430256, reserve, hard, 1, disk, -1));
    assert(reserve_exhausted(511 * 1024, reserve, hard, 1, disk, 0));
    assert(!reserve_exhausted(reserve, reserve, hard, 0, 0, -1));
}
