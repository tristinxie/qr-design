#include "QRDesignBridge.h"
// Vendored MIT-licensed encoder; the wrapper also exposes the exact function
// mask and Reed–Solomon word/block map for bounded artistic edits.
#include "../Vendor/Nayuki/qrcodegen.c"
int qrdesign_encode(const uint8_t *bytes, size_t length, int minVersion, int mask,
                    uint8_t *modules, uint8_t *functions, int32_t *wordByCell,
                    int32_t *blockByWord, int32_t *eccPerBlock, int32_t *blockCount) {
    uint8_t temp[qrcodegen_BUFFER_LEN_MAX], qr[qrcodegen_BUFFER_LEN_MAX];
    if (length > 2953 || minVersion < 1 || minVersion > 40 || mask < -1 || mask > 7) return 0;
    memcpy(temp, bytes, length);
    if (!qrcodegen_encodeBinary(temp, length, qr, qrcodegen_Ecc_HIGH,
                              minVersion, 40, (enum qrcodegen_Mask)mask, false)) return 0;
    int n = qrcodegen_getSize(qr), version = (n - 17) / 4;
    initializeFunctionModules(version, temp);
    for (int y=0;y<n;y++) for(int x=0;x<n;x++) {
        int index=y*n+x;
        modules[index]=qrcodegen_getModule(qr,x,y);
        functions[index]=qrcodegen_getModule(temp,x,y);
        wordByCell[index]=-1;
    }
    int rawWords=getNumRawDataModules(version)/8, bit=0;
    for(int right=n-1;right>=1;right-=2) {
        if(right==6) right=5;
        for(int vert=0;vert<n;vert++) for(int j=0;j<2;j++) {
            int x=right-j;
            bool upward=((right+1)&2)==0;
            int y=upward ? n-1-vert : vert;
            if(!qrcodegen_getModule(temp,x,y) && bit<rawWords*8) wordByCell[y*n+x]=bit++/8;
        }
    }
    int blocks=NUM_ERROR_CORRECTION_BLOCKS[qrcodegen_Ecc_HIGH][version];
    int ecc=ECC_CODEWORDS_PER_BLOCK[qrcodegen_Ecc_HIGH][version];
    int dataLen=getNumDataCodewords(version,qrcodegen_Ecc_HIGH);
    int shortBlocks=blocks-rawWords%blocks;
    int shortData=rawWords/blocks-ecc;
    for(int i=0;i<blocks;i++) {
        int len=shortData+(i<shortBlocks?0:1);
        for(int j=0,k=i;j<len;j++,k+=blocks) {
            if(j==shortData) k-=shortBlocks;
            blockByWord[k]=i;
        }
        for(int j=0,k=dataLen+i;j<ecc;j++,k+=blocks) blockByWord[k]=i;
    }
    *eccPerBlock=ecc; *blockCount=blocks;
    return n;
}
