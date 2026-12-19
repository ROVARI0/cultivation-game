function love.conf(t)
    t.identity = "cultivation-project3-world-v5"
    t.appendidentity = true -- Project code takes priority. Retain the existing save identity.
    t.version = "11.5"
    t.window.title = "Cultivation | Sunlit Meadow"
    t.window.width = 1280
    t.window.height = 720
    t.window.minwidth = 640
    t.window.minheight = 400
    t.window.resizable = true
    t.window.vsync = 1
end