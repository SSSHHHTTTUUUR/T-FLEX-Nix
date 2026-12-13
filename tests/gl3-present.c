// Проверка переходов состояния без X-сервера и драйвера.
#include "../scripts/gl3-present.c"
#include <assert.h>

static GLint fbo, buffer, is_double, limit;
static int draws, changes;
static GLenum seen;

static void query(GLenum key, GLint *out)
{
    switch (key) {
    case GL_DRAW_FRAMEBUFFER_BINDING: *out = fbo; break;
    case GL_DRAW_BUFFER: *out = buffer; break;
    case GL_MAX_UNIFORM_BLOCK_SIZE:
    case GL_MAX_TEXTURE_BUFFER_SIZE: *out = limit; break;
    case GL_DOUBLEBUFFER: *out = is_double; break;
    default: assert(0);
    }
}

static void select_buffer(GLenum value)
{
    ++changes;
    buffer = value;
}

static void record(GLenum mode, GLint first, GLsizei count)
{
    assert(mode == GL_TRIANGLE_STRIP && first == 0 && count > 0);
    ++draws;
    seen = buffer;
}

int main(void)
{
    draw_arrays = record;
    get_integer = query;
    draw_buffer = select_buffer;
    limit_only = 0;
    assert(eglGetProcAddress("glDrawArrays") == (Proc)present);
    limit_only = 1;
    assert(eglGetProcAddress("glDrawArrays") != (Proc)present);
    __typeof__(get_integer) read_limit =
        (__typeof__(get_integer))eglGetProcAddress("glGetIntegerv");
    GLint result;
    limit = 1 << 30;
    read_limit(GL_MAX_UNIFORM_BLOCK_SIZE, &result);
    assert(result == 65536);
    read_limit(GL_MAX_TEXTURE_BUFFER_SIZE, &result);
    assert(result == limit);
    limit = 16384;
    read_limit(GL_MAX_UNIFORM_BLOCK_SIZE, &result);
    assert(result == limit);

    is_double = 1;
    present(GL_TRIANGLE_STRIP, 0, 4);
    assert(draws == 1 && changes == 2 && seen == GL_BACK && buffer == GL_NONE);
    fbo = 1;
    present(GL_TRIANGLE_STRIP, 0, 4);
    assert(seen == GL_NONE && changes == 2);
    fbo = 0;
    present(GL_TRIANGLE_STRIP, 0, 6);
    assert(seen == GL_NONE && changes == 2);
    is_double = 0;
    present(GL_TRIANGLE_STRIP, 0, 4);
    assert(seen == GL_NONE && changes == 2);
    is_double = 1;
    buffer = GL_FRONT;
    present(GL_TRIANGLE_STRIP, 0, 4);
    assert(draws == 5 && seen == GL_FRONT && changes == 2);
}
