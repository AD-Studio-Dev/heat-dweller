function love.conf(t)
  t.gammacorrect = false
  t.window.title = 'Heat Dweller'
  -- Launch as a standard BORDERED window, maximized: it fills the screen but keeps
  -- the OS frame, title bar and minimize / maximize / close buttons. Not fullscreen.
  -- main.lua re-applies these flags in love.load (View.setNormalWindow) and calls
  -- love.window.maximize(), which works on every LÖVE 11.x build. Press F or F11 to
  -- toggle between this window and a borderless desktop window.
    t.window.fullscreen = false
  t.window.display = 1
  t.window.width = 1120
  t.window.height = 630
  t.window.minwidth = 560
  t.window.minheight = 315
  t.window.borderless = true
  t.window.resizable = false
  t.window.maximized = false
  t.window.highdpi = true
  t.window.vsync = true
end