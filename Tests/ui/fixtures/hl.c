#include <stdio.h>
/* 色付けの確認
   ブロックコメントは複数行 */
static int count = 42; // 行コメント

int main(void) {
    char *s = "こんにちは\"世界\"";
    for (int i = 0; i < count; i++) {
        if (s == NULL) return -1;
        printf("%d\n", i);
    }
    return 0;
}
