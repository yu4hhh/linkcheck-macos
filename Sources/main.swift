import AppKit

let app = NSApplication.shared
let controller = MenuController()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
