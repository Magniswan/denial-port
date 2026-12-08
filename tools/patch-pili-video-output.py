"""Apply the embedded video texture cleanup fix to the locked media_kit source."""
import json
from pathlib import Path

work = Path('/opt/pen-mobile-build/piliplus')
config = json.loads((work / '.dart_tool/package_config.json').read_text())
package = next(p for p in config['packages'] if p['name'] == 'media_kit_video')
root = Path(package['rootUri'].removeprefix('file://'))
file = root / 'linux/texture_gl.cc'
text = file.read_text()
marker = '// Release the old export target as well as the mpv render target.'
if marker not in text:
    old = '''      if (!first_frame) {
        glDeleteTextures(1, &self->mpv_texture);
        glDeleteFramebuffers(1, &self->fbo);
        if (self->egl_image != EGL_NO_IMAGE_KHR) {
          eglDestroyImageKHR(egl_display, self->egl_image);
        }
      }'''
    new = '''      if (!first_frame) {
        glDeleteTextures(1, &self->mpv_texture);
        glDeleteFramebuffers(1, &self->fbo);
        if (self->egl_image != EGL_NO_IMAGE_KHR) {
          eglDestroyImageKHR(egl_display, self->egl_image);
          self->egl_image = EGL_NO_IMAGE_KHR;
        }
        // Release the old export target as well as the mpv render target.
        glDeleteTextures(1, &self->export_texture);
        glDeleteFramebuffers(1, &self->export_fbo);
        self->export_texture = 0;
        self->export_fbo = 0;
      }'''
    assert old in text, 'Locked media_kit texture implementation changed'
    file.write_text(text.replace(old, new, 1))
# Flutter may sample the external texture again for a controls or danmaku
# repaint. mpv owns frame timing, so keep the completed EGLImage in that case.
text = file.read_text()
anchor = '''    // Bind mpv's FBO'''
if 'MPV_RENDER_UPDATE_FRAME' not in text:
    assert text.count(anchor) == 1, 'Locked media_kit GL render path changed'
    text = text.replace(anchor, '''    const auto updates = mpv_render_context_update(render_context);
    if (!first_frame && !resize && !(updates & MPV_RENDER_UPDATE_FRAME)) {
      eglMakeCurrent(flutter_display, flutter_draw, flutter_read, flutter_context);
      *target = GL_TEXTURE_2D;
      *name = self->name;
      *width = self->current_width;
      *height = self->current_height;
      return TRUE;
    }

''' + anchor)
    file.write_text(text)

# A paused video receives no periodic mpv update callbacks. Schedule the
# texture resize explicitly when the pen rotates or the player changes layout.
output = root / 'linux/video_output.cc'
text = output.read_text()
old = '''  if (self->texture_gl) {
    self->width = width;
    self->height = height;
  }'''
new = '''  if (self->texture_gl && (self->width != width || self->height != height)) {
    self->width = width;
    self->height = height;
    fl_texture_registrar_mark_texture_frame_available(
        self->texture_registrar, FL_TEXTURE(self->texture_gl));
  }'''
if new not in text:
    assert text.count(old) == 1, 'Locked media_kit resize path changed'
    output.write_text(text.replace(old, new))
# Render into an EGLImage sibling rather than the texture from which the image
# was created. The Mali-G52 can then share the rendered pixels with Flutter
# without a per-frame blit. Keep the original targets for unsupported drivers.
text = file.read_text()
if 'gboolean shared_render_target;' not in text:
    def replace_once(old, new):
        global text
        assert text.count(old) == 1, 'Locked media_kit GL implementation changed'
        text = text.replace(old, new, 1)

    replace_once('  guint32 current_width;', '''  gboolean shared_render_target;
  guint32 current_width;''')
    anchor = '      // Flush to ensure mpv\'s texture is ready'
    replace_once(anchor, '''      self->shared_render_target = FALSE;
      const char* renderer = reinterpret_cast<const char*>(glGetString(GL_RENDERER));
      if (g_getenv("PILIPLUS_PEN") && g_strcmp0(renderer, "Mali-G52") == 0 &&
          self->egl_image != EGL_NO_IMAGE_KHR) {
        GLuint sibling = 0;
        glGenTextures(1, &sibling);
        glBindTexture(GL_TEXTURE_2D, sibling);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, self->egl_image);
        glBindFramebuffer(GL_FRAMEBUFFER, self->fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, sibling, 0);
        if (glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) {
          glDeleteTextures(1, &self->mpv_texture);
          self->mpv_texture = sibling;
          self->shared_render_target = TRUE;
          g_message("PILIPLUS_SHARED_FRAME width=%d height=%d", required_width, required_height);
        } else {
          glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                                 self->mpv_texture, 0);
          glDeleteTextures(1, &sibling);
        }
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glBindTexture(GL_TEXTURE_2D, 0);
      }

''' + anchor)
    start = text.index('    glBindFramebuffer(GL_READ_FRAMEBUFFER')
    end = text.index('GL_COLOR_BUFFER_BIT, GL_NEAREST);', start) + len('GL_COLOR_BUFFER_BIT, GL_NEAREST);')
    blit = text[start:end]
    replace_once(blit, '    if (!self->shared_render_target) {\n' +
                 '\n'.join('  ' + line for line in blit.splitlines()) + '\n    }')
    file.write_text(text)
print('media_kit: texture cleanup, frame reuse, paused resize and Mali shared target applied')
