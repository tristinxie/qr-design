#include <stdint.h>
#include <stddef.h>
// Caller allocates 177*177 entries for cell arrays and 3706 for blockByWord.
int qrdesign_encode(const uint8_t *bytes, size_t length, int minVersion, int mask,
                    uint8_t *modules, uint8_t *functions, int32_t *wordByCell,
                    int32_t *blockByWord, int32_t *eccPerBlock, int32_t *blockCount);
