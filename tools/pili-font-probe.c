#include <fontconfig/fontconfig.h>
#include <stdio.h>
int main(void) {
    if (!FcInit()) return 1;
    FcPattern *pattern = FcPatternCreate();
    FcObjectSet *objects = FcObjectSetBuild(FC_FAMILY, FC_FILE, NULL);
    FcFontSet *fonts = FcFontList(NULL, pattern, objects);
    printf("FONT_COUNT=%d\n", fonts ? fonts->nfont : 0);
    if (fonts) for (int i = 0; i < fonts->nfont && i < 12; ++i) {
        FcChar8 *file = NULL, *family = NULL;
        FcPatternGetString(fonts->fonts[i], FC_FILE, 0, &file);
        FcPatternGetString(fonts->fonts[i], FC_FAMILY, 0, &family);
        printf("FONT family=%s file=%s\n", family, file);
    }
    FcPatternAddString(pattern, FC_FAMILY, (FcChar8 *)"sans-serif");
    FcConfigSubstitute(NULL, pattern, FcMatchPattern);
    FcDefaultSubstitute(pattern);
    FcResult result;
    FcPattern *match = FcFontMatch(NULL, pattern, &result);
    FcChar8 *family = NULL;
    if (match) FcPatternGetString(match, FC_FAMILY, 0, &family);
    printf("SANS_MATCH=%s\n", family ? (char *)family : "NONE");
    return fonts && fonts->nfont && match ? 0 : 2;
}
