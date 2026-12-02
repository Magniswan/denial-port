#include <sys/prctl.h>
static int engine_thread(void) { char n[16]={0}; prctl(PR_GET_NAME,n); return !strncmp(n,"io.flutter",10) || !strncmp(n,"flutter-",8); }
typedef const unsigned char *(*get_string_fn)(unsigned);
typedef const unsigned char *(*get_string_i_fn)(unsigned, unsigned);
typedef void (*get_integer_fn)(unsigned, int *);
static const unsigned gl_extensions = 0x1f03;
static const unsigned gl_num_extensions = 0x821d;
static int hidden_extension(const char *name, size_t length) {
    const char *prefix = "GL_EXT_multisampled_render_to_texture";
    return (length == strlen(prefix) || (length == strlen(prefix) + 1 && name[length - 1] == '2')) &&
        !memcmp(name, prefix, strlen(prefix));
}
static const unsigned char *filtered_string(unsigned name) {
    static _Thread_local char filtered[16384];
    const unsigned char *original = ((get_string_fn)vendor_address("glGetString"))(name);
    if (engine_thread() && name == 0x1f02)
        return (const unsigned char *)"OpenGL ES 2.0 Mali compatibility";
    if (engine_thread() && name == 0x8b8c)
        return (const unsigned char *)"OpenGL ES GLSL ES 1.00";
    if (name != gl_extensions || !original) return original;
    const char *start = (const char *)original;
    size_t used = 0;
    while (*start) {
        size_t n = strcspn(start, " ");
        if (n && !hidden_extension(start, n) && used + n + 2 < sizeof(filtered)) {
            if (used) filtered[used++] = ' ';
            memcpy(filtered + used, start, n);
            used += n;
        }
        start += n;
        if (*start) ++start;
    }
    filtered[used] = 0;
    return (const unsigned char *)filtered;
}
static const unsigned char *filtered_string_i(unsigned name, unsigned index) {
    get_string_i_fn real = (get_string_i_fn)vendor_address("glGetStringi");
    if (name != gl_extensions) return real(name, index);
    int count = 0;
    ((get_integer_fn)vendor_address("glGetIntegerv"))(gl_num_extensions, &count);
    for (int i = 0; i < count; ++i) {
        const unsigned char *item = real(name, i);
        if (item && !hidden_extension((const char *)item, strlen((const char *)item)) && index-- == 0)
            return item;
    }
    return real(name, count);
}
static void filtered_integer(unsigned name, int *value) {
    ((get_integer_fn)vendor_address("glGetIntegerv"))(name, value);
    if (engine_thread() && name == 0x821b) { *value = 2; return; }
    if (engine_thread() && name == 0x821c) { *value = 0; return; }
    if (name != gl_num_extensions || !value) return;
    get_string_i_fn real = (get_string_i_fn)vendor_address("glGetStringi");
    int count = *value;
    for (int i = 0; i < count; ++i) {
        const unsigned char *item = real(gl_extensions, i);
        if (item && hidden_extension((const char *)item, strlen((const char *)item))) --*value;
    }
}
