// Record the precise compiler failure when a newly opened surface goes black.
static void report_shader_error(unsigned object, int program) {
    typedef void (*query_fn)(unsigned, unsigned, int *);
    typedef void (*text_fn)(unsigned, int, int *, char *);
    const char *query_name = program ? "glGetProgramiv" : "glGetShaderiv";
    const char *log_name = program ? "glGetProgramInfoLog" : "glGetShaderInfoLog";
    query_fn query = (query_fn)vendor_address(query_name);
    text_fn read_log = (text_fn)vendor_address(log_name);
    int success = 0;
    query(object, program ? 0x8b82 : 0x8b81, &success);
    if (success) return;

    char message[4096] = {0};
    int length = 0;
    read_log(object, sizeof(message) - 1, &length, message);
    fprintf(stderr, "DENIAL_MALI_%s_FAILED id=%u %s\n",
            program ? "LINK" : "SHADER", object, message);
    const char *directory = getenv("DENIAL_GL_DIAGNOSTICS_DIR");
    if (program || !directory || directory[0] != '/') return;
    int source_length = 0;
    query(object, 0x8b88, &source_length);
    if (source_length <= 0 || source_length > 1024 * 1024) return;
    char *source = calloc((size_t)source_length + 1, 1);
    if (!source) return;
    ((text_fn)vendor_address("glGetShaderSource"))(object, source_length, &length, source);
    char path[4096];
    int path_length = snprintf(path, sizeof(path), "%s/failed-shader-%u.glsl", directory, object);
    if (path_length > 0 && (size_t)path_length < sizeof(path)) {
        int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
        if (fd >= 0) {
            if (length > 0) (void)write(fd, source, (size_t)length);
            close(fd);
        }
    }
    free(source);
}

static void compile_shader(unsigned shader) {
    ((void (*)(unsigned))vendor_address("glCompileShader"))(shader);
    report_shader_error(shader, 0);
}

static void link_program(unsigned program) {
    ((void (*)(unsigned))vendor_address("glLinkProgram"))(program);
    report_shader_error(program, 1);
}
