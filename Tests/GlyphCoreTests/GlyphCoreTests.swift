import GlyphCore
import Foundation

private var errors = 0
private func fail(_ detail: String, _ line: UInt) {
    errors += 1
    FileHandle.standardError.write(Data("GlyphCoreTests.swift:\(line): \(detail)\n".utf8))
}
private func check(_ result: Bool,_ message: String = "Expected true",line: UInt = #line) {
    if !result { fail(message,line) }
}
private func equal<T:Equatable>(_ actual: T,_ expected: T,_ message: String = "",line: UInt = #line) {
    if actual != expected { fail("Expected \(expected), received \(actual). \(message)",line) }
}
private func isFalse(_ result: Bool,_ message: String = "",line: UInt = #line) { check(!result,message,line:line) }
private func isNil<T>(_ value: T?,line: UInt = #line) { check(value == nil,"Expected nil",line:line) }
private func atLeast<T:Comparable>(_ value: T,_ minimum: T,line: UInt = #line) { check(value >= minimum,"Expected at least \(minimum)",line:line) }
private func greater<T:Comparable>(_ value: T,_ minimum: T,line: UInt = #line) { check(value > minimum,"Expected greater than \(minimum)",line:line) }
private func throwsError<T>(_ body: @autoclosure () throws -> T,line: UInt = #line) {
    do { _ = try body(); fail("Expected an error",line) } catch {}
}
private func unwrap<T>(_ value: T?,line: UInt = #line) throws -> T {
    guard let value else { throw ProjectError.invalid("Expected a value at line \(line).") }
    return value
}


struct GlyphCoreTests {
    func testNativeRoundTripIsStableAndEditabilitySurvives() throws {
        var p = Project.example()
        p.guides.append(Guide(vertical:true,coordinate:-3))
        let model = try p.encoded()
        equal(try Project.decode(model),p)
        equal(try Project.decode(model).encoded(),model)
        let layer = try unwrap(p.elements.first { $0.name == "Gateway" })
        let edge = try unwrap(p.elements.first { $0.end.target == layer.id })
        let start = p.resolved(edge.end).cell
        p.move([layer.id],by:Cell(8,-2))
        equal(p.resolved(edge.end).cell,start+Cell(8,-2))
    }

    func testGroupingAndDuplicationRemapLinksAndKeepLocks() throws {
        var p = Project.example()
        let start = try unwrap(p.elements.first { $0.name == "Client" })
        let end = try unwrap(p.elements.first { $0.name == "Gateway" })
        let edge = try unwrap(p.elements.first { $0.start.target == start.id })
        let g = try unwrap(p.group([start.id,end.id,edge.id]))
        let frag = p.fragment([g])
        equal(frag.elements.count,4)
        let new = try unwrap(p.insert(frag,offset:Cell(3,7)).first)
        let kids = p.children(of:new)
        let newLine = try unwrap(kids.first { $0.kind == .line })
        let newClient = try unwrap(kids.first { $0.name == "Client" })
        equal(newLine.start.target,newClient.id)
        equal(newClient.box.origin,start.box.origin+Cell(3,7))
        p.update(new) { $0.locked = true; $0.hidden = true }
        check(p.isLocked(newClient.id))
        check(p.isHidden(newClient.id))
        p.move([new],by:Cell(8,2))
        equal(p.element(newClient.id)?.box,newClient.box)
        p.update(new) { $0.locked = false }
        equal(p.ungroup([new]).count,3)
        try p.validate()
    }

    func testDeleteDetachesAtLastResolvedPosition() throws {
        var p = Project.example()
        let line = try unwrap(p.elements.first { $0.kind == .line })
        let target = try unwrap(line.start.target)
        let pos = p.resolved(line.start).cell
        p.remove([target])
        let detached = try unwrap(p.element(line.id)).start
        isNil(detached.target)
        equal(detached.cell,pos)
        try p.validate()
    }

    func testOrthogonalRouteAvoidsAnObstacle() throws {
        var p = Project()
        let blocker = Element(.rectangle,Box(4,-2,4,5))
        var line = Element(.line,Box(0,0,1,1))
        line.start = Endpoint(Cell(0,0)); line.end = Endpoint(Cell(12,0))
        p.elements = [blocker,line]
        let route = p.routeCells(line)
        equal(route.first,line.start.cell)
        equal(route.last,line.end.cell)
        check(route.allSatisfy { !blocker.box.contains($0) })
        check(zip(route,route.dropFirst()).allSatisfy { abs($0.x-$1.x)+abs($0.y-$1.y)==1 })
    }

    func testClipDoesNotChangeVisibleConnectorCellsOrDashPhase() {
        var p = Project()
        var line = Element(.line,Box(0,0,1,1))
        line.start = Endpoint(Cell(-20,-13)); line.end = Endpoint(Cell(30,23))
        line.style.dashOn = 3; line.style.dashOff = 2
        for route in Routing.allCases {
            line.routing = route; p.elements = [line]
            let r = p.rendered(in:Box(-21,-14,53,40))
            let box = Box(-5,-3,12,11)
            let cropped = p.rendered(in:box)
            equal(cropped.pixels,r.pixels.filter { box.contains($0.key) },route.rawValue)
        }
        line.start = Endpoint(Cell(-900_000,0)); line.end = Endpoint(Cell(900_000,0))
        line.routing = .orthogonal; line.style.dashOn = 0; p.elements = [line]
        equal(p.rendered(in:Box(0,0,20,1)).text(),String(repeating:"─",count:20))
    }

    func testRasterPreservesUnicodeWidthAndASCIIGrid() throws {
        var p = Project()
        p.elements = [try Project.plainText("┌─┐\n│花\n└─┘")]
        let svg = try p.renderForExport()
        equal(svg.text().components(separatedBy:"\n").map(displayWidth),[3,3,3])
        let a = try p.renderForExport(ascii:true)
        equal(a.text(),"+-+\n|?\n+-+")
        var mask = Element(.surface,Box(2,1,1,1))
        mask.marks = [Mark(.zero,"#")]
        p.elements.append(mask)
        equal(try p.renderForExport().text().components(separatedBy:"\n")[1],"│ #")
    }

    func testShapeFillAndCharacterOverrideStayInLayer() {
        var p = Project()
        var a = Element(.rectangle,Box(0,0,7,4))
        a.style.fill = "."
        a.marks = [Mark(Cell(2,1),""),Mark(Cell(3,1),"#")]
        p.elements = [a]
        equal(p.rendered(in:a.box).text(),
                       "┌─────┐\n│. #..│\n│.....│\n└─────┘")
        p.move([a.id],by:Cell(-50,26))
        equal(p.rendered(in:Box(-50,26,7,4)).pixels[Cell(-47,27)]?.glyph,"#")
    }

    func testFloodStopsAtBoundaryAndHonorsLimit() {
        let b = Box(0,0,6,6)
        let match: (Cell) -> Bool = { $0.x != 4 && $0.y != 4 }
        equal(flood(from:Cell(1,1),in:b,matching:match)?.count,16)
        isNil(flood(from:Cell(1,1),in:b,matching:match,limit:12))
        equal(flood(from:Cell(4,1),in:b,matching:match),[])
    }

    func testBundledFontsLoadAndCustomFontsRenderSameAcrossDocuments() throws {
        atLeast(Figlet.builtins.count,38)
        for name in Figlet.builtins {
            let rows = try Figlet.render("Glyph",font:name)
            isFalse(rows.joined().isEmpty,name)
        }
        let alphabet = (32...126).compactMap(UnicodeScalar.init).map { Character($0) }
        let rows = (alphabet + Array("ÄÖÜäöüß")).map { String($0)+String($0)+"@@" }
        let source = "flf2a$ 1 1 5 0 0\n" + rows.joined(separator:"\n") + "\n"
        try Figlet.validateFont(source)
        equal(try Figlet.render("HI",font:"Imported",custom:["Imported":source]),["HHII"])
        throwsError(try Figlet.validateFont("flf2a$ 999999 1 1 0 0"))
    }

    func testExportFormatsAndEscaping() throws {
        var p = Project()
        p.elements = [try Project.plainText("<tag> & ' \\ ```\nGLYPHGRID")]
        let svg = String(decoding:try p.export(.svg),as:UTF8.self)
        check(svg.contains("&lt;")); check(svg.contains("&amp;"))
        let md = String(decoding:try p.export(.markdown),as:UTF8.self)
        check(md.hasPrefix("````text"))
        let shell = String(decoding:try p.export(.shell),as:UTF8.self)
        check(shell.hasPrefix("cat <<'GLYPHGRID_'"))
        let python = String(decoding:try p.export(.python),as:UTF8.self)
        check(python.contains("\\'")); check(python.contains("\\\\"))
        let scene = try p.pngScene()
        check((scene["pixels"] as? [[Any]])?.isEmpty == false)
        equal((scene["box"] as? [Int])?.last,2)
        var opt = ExportOptions(); opt.region = Box(1,0,3,1); opt.prefix = "# "
        equal(String(decoding:try p.export(.text,options:opt),as:UTF8.self),"# tag\n")
    }

    func testRejectsInvalidHierarchyAndHugeExport() throws {
        var p = Project()
        var g = Element(.group,Box(0,0,1,1)); g.parent = g.id
        p.elements = [g]
        throwsError(try Project.decode(p.encoded()))
        p.elements = [try Project.plainText("A"),try Project.plainText("B",at:Cell(100_000,0))]
        throwsError(try p.renderForExport())
        throwsError(try ObjectTableImport.decode(Data([0xff,0x4d,0x4f,0x4e,0x4f,0x50,0x49,0x43,0x01])))
    }

    func testDistributeUnequalShapesBetweenOutermostEdges() throws {
        let a = Element(.rectangle,Box(0,4,4,3))
        let b = Element(.rectangle,Box(7,2,6,4))
        let c = Element(.rectangle,Box(24,1,3,3))
        let d = Element(.rectangle,Box(31,5,8,3))
        var line = Element(.line,Box(0,0,1,1))
        line.start = Endpoint(.zero,target:b.id,side:.west)
        var p = Project()
        p.elements = [d, b, line, a, c]
        try p.distribute(Set(p.elements.map(\.id)),along:.horizontal)
        equal(try unwrap(p.element(a.id)).box,a.box)
        equal(try unwrap(p.element(d.id)).box,d.box)
        equal(try unwrap(p.element(b.id)).box,Box(10,2,6,4))
        equal(try unwrap(p.element(c.id)).box,Box(22,1,3,3))
        equal(p.resolved(line.start).cell.x,10)
    }

    func testDistributeUsesWholeCellsAndLeavesLockedShapesUntouched() throws {
        let a = Element(.rectangle,Box(1,-12,3,3))
        let b = Element(.rectangle,Box(2,-5,3,5))
        let c = Element(.rectangle,Box(3,12,3,2))
        let d = Element(.rectangle,Box(4,18,3,6))
        var p = Project()
        p.elements = [a,b,c,d]
        let ids = Set(p.elements.map(\.id))
        p.update(c.id) { $0.locked = true }
        let locked = p
        throwsError(try p.distribute(ids,along:.vertical))
        equal(p,locked)
        p.update(c.id) { $0.locked = false }
        try p.distribute(ids,along:.vertical)
        equal(p.elements.map(\.box.origin),[Cell(1,-12),Cell(2,-2),Cell(3,9),Cell(4,18)])
    }

    func testEditableObjectTableImport() throws {
        let source = #"""
        {"header":{"v":2},"objects":{
          "doc":{"type_id":0,"canvas_refs":["canvas"]},
          "canvas":{"type_id":1,"origin":"0,0","subshape_refs":["line","group"]},
          "group":{"type_id":3,"name":"Nodes","origin":"3,4","subshape_refs":["b","a"]},
          "a":{"type_id":20,"name":"Source","origin":"0,0","frame_anchor_ref":"p","frame_size":"9,3","rectangular_border_enabled":true,"model_text":"t","position_refs":["east"]},
          "p":{"type_id":11,"point":"2,0"},
          "t":{"type_id":27,"enabled":true,"alignment":1,"text":"SOURCE"},
          "east":{"type_id":12,"rect_position":16},
          "b":{"type_id":20,"name":"Destination","origin":"20,0","frame_size":"16,3","rectangular_border_enabled":true,"position_refs":["west"]},
          "west":{"type_id":12,"rect_position":15},
          "line":{"type_id":5,"name":"Flow","line_type":3,"segment_end_refs":["s","e"]},
          "s":{"type_id":10,"position_ref":"east","head_type":0},
          "e":{"type_id":10,"position_ref":"west","head_type":1}
        }}
        """#
        var p = try ObjectTableImport.decode(Data(source.utf8)).project
        equal(p.layers().map(\.name),["Nodes","Source","Destination","Flow"])
        let a = try unwrap(p.elements.first { $0.name == "Source" })
        let line = try unwrap(p.elements.last)
        equal(a.box.origin,Cell(5,4))
        equal(line.start.target,a.id)
        equal(line.endTip,.arrow)
        p.move([a.id],by:Cell(1,0))
        equal(p.resolved(line.start).cell,Cell(14,5))
        check(try p.renderForExport().text().contains("SOURCE"))
    }
}


@main
struct RunChecks {
    static func main() {
        let checks = GlyphCoreTests()
        let cases: [(String,() throws -> Void)] = [
            ("NativeRoundTripIsStableAndEditabilitySurvives", checks.testNativeRoundTripIsStableAndEditabilitySurvives),
            ("GroupingAndDuplicationRemapLinksAndKeepLocks", checks.testGroupingAndDuplicationRemapLinksAndKeepLocks),
            ("DeleteDetachesAtLastResolvedPosition", checks.testDeleteDetachesAtLastResolvedPosition),
            ("OrthogonalRouteAvoidsAnObstacle", checks.testOrthogonalRouteAvoidsAnObstacle),
            ("ClipDoesNotChangeVisibleConnectorCellsOrDashPhase", checks.testClipDoesNotChangeVisibleConnectorCellsOrDashPhase),
            ("RasterPreservesUnicodeWidthAndASCIIGrid", checks.testRasterPreservesUnicodeWidthAndASCIIGrid),
            ("ShapeFillAndCharacterOverrideStayInLayer", checks.testShapeFillAndCharacterOverrideStayInLayer),
            ("FloodStopsAtBoundaryAndHonorsLimit", checks.testFloodStopsAtBoundaryAndHonorsLimit),
            ("BundledFontsLoadAndCustomFontsRenderSameAcrossDocuments", checks.testBundledFontsLoadAndCustomFontsRenderSameAcrossDocuments),
            ("ExportFormatsAndEscaping", checks.testExportFormatsAndEscaping),
            ("RejectsInvalidHierarchyAndHugeExport", checks.testRejectsInvalidHierarchyAndHugeExport),
            ("DistributeUnequalShapesBetweenOutermostEdges", checks.testDistributeUnequalShapesBetweenOutermostEdges),
            ("DistributeUsesWholeCellsAndLeavesLockedShapesUntouched", checks.testDistributeUsesWholeCellsAndLeavesLockedShapesUntouched),
            ("EditableObjectTableImport", checks.testEditableObjectTableImport),
        ]
        for (name,run) in cases {
            let before = errors
            do { try run() } catch { fail(error.localizedDescription,#line) }
            print("\(before == errors ? "PASS" : "FAIL") \(name)")
        }
        print("\(cases.count) renderer and document checks; \(errors) failures")
        if errors > 0 { exit(1) }
    }
}
