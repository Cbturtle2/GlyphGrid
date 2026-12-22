import Foundation

extension Project {
    public static func example(_ index: Int = 0) -> Project {
        var p = Project()
        func node(_ name: String, _ text: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: String = "") -> Element {
            var e = Element(.rectangle,Box(x,y,w,h),name:name)
            e.text = text
            e.style.border = .rounded
            e.style.opaque = true
            e.style.horizontal = .center
            e.style.vertical = .center
            e.style.borderInk = color
            p.elements.append(e); return e
        }
        func label(_ name: String, _ text: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: String = "") {
            var e = Element(.text,Box(x,y,w,h),name:name)
            e.text = text; e.style.ink = color; e.style.wrap = false
            p.elements.append(e)
        }
        func line(_ a: Element, _ b: Element, _ from: Side, _ to: Side, tips: (Terminal,Terminal) = (.none,.arrow), route: Routing = .orthogonal) {
            var e = Element(.line,Box(0,0,1,1),name:"\(a.name) → \(b.name)")
            e.start = Endpoint(a.box.center,target:a.id,side:from)
            e.end = Endpoint(b.box.center,target:b.id,side:to)
            e.startTip = tips.0; e.endTip = tips.1; e.routing = route
            p.elements.append(e)
        }
        let blue = "#5979d9", green = "#367f71", purple = "#966bc4"
        switch index {
        case 1:
            let a = node("Orders","ORDERS\n──────────\nid     PK\nuser   FK",0,0,18,8,green)
            let b = node("Customers","CUSTOMERS\n──────────\nid      PK\nemail",34,0,18,8,blue)
            line(a,b,.east,.west,tips:(.optionalMany,.one))
        case 2:
            let a = node("Project","PROJECT",23,6,15,3,purple)
            let b = node("Research","RESEARCH",0,0,15,3,blue)
            let c = node("Design","DESIGN",46,0,15,3,blue)
            let d = node("Ship","SHIP",46,12,15,3,green)
            let e = node("Build","BUILD",0,12,15,3,green)
            line(a,b,.west,.east); line(a,c,.east,.west); line(a,d,.east,.west); line(a,e,.west,.east)
        case 3:
            var e = Element(.banner,Box(0,0,43,6),name:"FIGlet banner")
            e.text = "HELLO!"; e.style.font = "Slant"; p.elements = [e]
        default:
            label("Title","REQUEST PIPELINE",0,0,44,1,blue)
            label("Subtitle","01  /  SYSTEM OVERVIEW",0,2,44,1)
            let client = node("Client","CLIENT",0,5,13,5,blue)
            let gateway = node("Gateway","API GATEWAY",22,5,17,5,purple)
            let worker = node("Worker","WORKER",48,5,13,5,green)
            let store = node("Storage","CACHE\n& STORAGE",22,15,17,5,blue)
            line(client,gateway,.east,.west); line(gateway,worker,.east,.west); line(gateway,store,.south,.north)
            label("Caption","→  request flow",0,22,30,1,green)
        }
        return p
    }
}
