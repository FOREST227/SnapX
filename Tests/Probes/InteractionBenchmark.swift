import AppKit
import CoreGraphics
import Foundation
import Darwin
import SnapXCore

// Test-only release executable. Synthetic captures, no live permission requests.
@main @MainActor struct Performance {
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    static func rss() -> Int {
        var v = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let rc = withUnsafeMutablePointer(to: &v) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        precondition(rc == KERN_SUCCESS)
        return Int(v.resident_size / 1024)
    }
    static func report(_ name: String, _ times: [UInt64]) {
        let sorted = times.sorted()
        print("\(name) n=\(times.count) p50_ns=\(sorted[(times.count-1)/2]) p95_ns=\(sorted[(95*times.count+99)/100-1]) max_ns=\(sorted.last!)")
    }
    static func bench(_ name: String, n: Int, _ op: (Int)->Void) {
        var times = [UInt64]()
        times.reserveCapacity(n)
        for i in 0..<(n+25) {
            autoreleasepool {
                let t = now()
                op(i)
                let elapsed = now() - t
                if i>=25 { times.append(elapsed) }
            }
        }
        report(name,times)
    }

    static func main() async throws {
        _ = NSApplication.shared
        precondition(ScreenshotHistory.defaultStorageDirectory()==nil && AppResources.downloads==nil)
        let screen = NSScreen.main!
        let bounds = CGRect(x:0,y:0,width:1920,height:1080)
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        func bitmap(_ width:Int,_ height:Int)->CGContext {
            CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:format)!
        }
        let source=bitmap(3840,2160)
        source.setFillColor(red:0.1, green:0.5, blue:0.3,alpha:1)
        source.fill(CGRect(x:0,y:0,width:3840,height:2160))
        let ptr=source.data!.assumingMemoryBound(to:UInt8.self)
        for y in 0..<350 {
            for x in 0..<3400 {
                let o=y*source.bytesPerRow+x*4
                ptr[o]=UInt8(truncatingIfNeeded:x*17);ptr[o+1]=UInt8(truncatingIfNeeded:y*23)
                ptr[o+2]=UInt8(truncatingIfNeeded:x+y)
            }
        }
        let frozen=source.makeImage()!
        let loupe=OpticalLoupeView(frame:.zero)
        let output = bitmap(Int(loupe.bounds.width) * 2, Int(loupe.bounds.height) * 2)
        output.translateBy(x: 0, y: CGFloat(output.height))
        output.scaleBy(x:2,y:-2)
        let graphics=NSGraphicsContext(cgContext:output,flipped:true)
        func sample(_ i:Int) {
            let pt=CGPoint(x:100 + i%1300,y:60 + i%100)
            loupe.update(at:pt,in:bounds,frozenImage:frozen)
            precondition(loupe.currentSample!.pixelX == 2*Int(pt.x))
        }
        bench("moving-sample",n:3000) { sample($0) }
        bench("same-pixel",n:3000) { _ in sample(2) }
        func draw() {
            output.clear(loupe.bounds)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=graphics
            loupe.draw(loupe.bounds)
            NSGraphicsContext.restoreGraphicsState()
        }
        bench("move-draw-2x",n:1200) { i in sample(i); draw() }
        sample(3);draw()
        let raw=output.data!.assumingMemoryBound(to:UInt8.self)
        var grid:[String]=[]
        for row in 1...5 {
            for col in 1...5 {
                let lens = OpticalLoupeView.lensRect
                let cell = Int(lens.width) / OpticalLoupeView.gridCount
                let y = Int(lens.minY) + row * cell + cell / 2
                let x = Int(lens.minX) + col * cell + cell / 2
                let o = 2 * y * output.bytesPerRow + 2 * x * 4
                grid.append("\(raw[o]).\(raw[o+1]).\(raw[o+2])")
            }
        }
        print("grid",grid.joined(separator:"/"))
        let board=SelectionOverlayCanvasView(frame:bounds,screen:screen, mode:.framed,hotKeyHint:"S",
            frozenImage:frozen, frozenWindows:[],captureHandler:{ _ in },cancelHandler:{})
        func mouse(_ kind:NSEvent.EventType,_ x:Int,_ y:Int)->NSEvent {
            NSEvent.mouseEvent(with:kind,location:board.convert(CGPoint(x:x,y:y),to:nil),modifierFlags:[],timestamp:0,
                windowNumber:0,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        board.mouseDown(with:mouse(.leftMouseDown,50,50))
        let events=(0..<320).map { mouse(.leftMouseDragged,200+$0,120+$0%80) }
        bench("drag-moving",n:1920) { i in board.mouseDragged(with:events[i%events.count]) }
        bench("drag-repeat",n:1920) { _ in board.mouseDragged(with:events[1]) }
        precondition(board.snapResult?.rect==CGRect(x:50,y:50,width:151,height:71))
        board.tearDown()
        let coordinator=CaptureCoordinator(captureDisplayImage:{ _ in frozen })
        for ids:[CGDirectDisplayID] in [[51],[51,52]] {
            var times=[UInt64]()
            for i in 0..<110 {
                let t=now()
                let ok=await coordinator.prepareCapture(displayIDs:ids)
                precondition(ok)
                let captured=await coordinator.imageForCapture(request:.area(.init(displayID:51,rect:CGRect(x:142,y:60,width:1440,height:900),scaleFactor:2,logicalSize:bounds.size)))
                precondition(captured?.size.width==1440)
                coordinator.cancelSelectionMode()
                if i>=10 {times.append(now()-t)}
                precondition(coordinator.resolveFullScreenImage(displayID:51).image==nil)
            }
            report("injected-\(ids.count)-crop-cancel",times)
        }
        let vm=ScreenshotEditorViewModel(image:NSImage(cgImage:frozen,size:bounds.size))
        let before=rss()
        bench("editor-append",n:900) { i in vm.addStepCounter(at:CGPoint(x:i,y:100)) }
        let after=rss()
        var undos=0
        while vm.canUndo { vm.undoLastAnnotation(); undos+=1 }
        print("editing rssStartKiB=\(before) rssAfterKiB=\(after) deltaKiB=\(after-before) undos=\(undos)")
        let first=rss()
        var releases=0
        for i in 0..<600 {
            weak var checked: SelectionOverlayCanvasView?
            autoreleasepool {
                let canvas=SelectionOverlayCanvasView(frame:bounds,screen:screen,mode:.framed,hotKeyHint:"S",frozenImage:frozen,frozenWindows:[],captureHandler:{_ in},cancelHandler:{})
                checked=canvas
                canvas.mouseMoved(with:mouse(.mouseMoved,320,290))
                canvas.tearDown()
            }
            if checked==nil {releases+=1}
            if (i+1)%100==0 {print("churn n=\(i+1) rssKiB=\(rss()) released=\(releases)");await Task.yield()}
        }
        print("cycles rssStartKiB=\(first) rssAfterKiB=\(rss()) released=\(releases)")
    }
}
