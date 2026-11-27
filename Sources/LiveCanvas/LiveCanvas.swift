// The Swift Programming Language
// https://docs.swift.org/swift-book

import SwiftUI
import Foundation

extension LiveCanvas where ClipShape == Rectangle {
    public init(viewModel: LiveCanvasViewModel<ViewContext>,
                @ViewBuilder viewBuilder: @escaping (Layer<ViewContext>) -> Content,
                @ViewBuilder controlOverlay: @escaping (Binding<Layer<ViewContext>>, Bool) -> OverlayContent
    ) {
        self.init(
            viewModel: viewModel,
            viewBuilder: viewBuilder,
            controlOverlay: controlOverlay,
            clipShape: { _ in Rectangle() }
        )
    }
}

extension LiveCanvas where OverlayContent == EmptyView {
    public init(viewModel: LiveCanvasViewModel<ViewContext>,
                @ViewBuilder viewBuilder: @escaping (Layer<ViewContext>) -> Content,
                @ViewBuilder clipShape: @escaping (Layer<ViewContext>) -> ClipShape
    ) {
        self.init(
            viewModel: viewModel,
            viewBuilder: viewBuilder,
            controlOverlay: { _, _ in EmptyView() },
            clipShape: clipShape
        )
    }
}

extension LiveCanvas where OverlayContent == EmptyView, ClipShape == Rectangle {
    public init(viewModel: LiveCanvasViewModel<ViewContext>,
                @ViewBuilder viewBuilder: @escaping (Layer<ViewContext>) -> Content
    ) {
        self.init(
            viewModel: viewModel,
            viewBuilder: viewBuilder,
            controlOverlay: { _, _ in EmptyView() },
            clipShape: { _ in Rectangle() }
        )
    }
}

public struct LiveCanvas<Content: View, OverlayContent: View, ClipShape: View, ViewContext>: View {
    
    @ObservedObject public var viewModel: LiveCanvasViewModel<ViewContext>
    @ViewBuilder public var viewBuilder: (Layer<ViewContext>) -> Content
    @ViewBuilder var overlayControls: (Binding<Layer<ViewContext>>, Bool) -> OverlayContent
    @ViewBuilder var clipShape: (Layer<ViewContext>) -> ClipShape

    public init(viewModel: LiveCanvasViewModel<ViewContext>,
                @ViewBuilder viewBuilder: @escaping (Layer<ViewContext>) -> Content,
                @ViewBuilder controlOverlay: @escaping (Binding<Layer<ViewContext>>, Bool) -> OverlayContent,
                @ViewBuilder clipShape: @escaping (Layer<ViewContext>) -> ClipShape
    ) {
        self.viewModel = viewModel
        self.viewBuilder = viewBuilder
        self.overlayControls = controlOverlay
        self.clipShape = clipShape
        self.viewModel.snapshotFunc = snapshot
    }
    
    func canvas(originSize: CGSize, renderSize: CGSize, onPaint: (() -> ())? = nil) -> some View {
        Canvas(
            opaque: true,
            rendersAsynchronously: false
        ) { context, size in
            
            onPaint?()
            
            let offset = CGSize(width: renderSize.width / originSize.width, 
                                height: renderSize.height / originSize.height)
            
            let rect = CGRect(origin: .zero, size: size.mul(offset))
            let path = Rectangle().path(in: rect)
            context.fill(path, with: .color(.white))
            
            for i in viewModel.layers.indices {
                
                if let symbol = context.resolveSymbol(id: viewModel.layers[i].id) {
                    if viewModel.layers[i].frame != .null {
                        let frame = viewModel.layers[i].frame
                        context.draw(symbol, in: CGRect(origin: frame.origin, size: frame.size).mul(offset))
                        
                    } else {
                        
                        let frame: CGRect
                        switch viewModel.layers[i].initialSize {
                        case .fill:
                            // Fill the frame
                            frame = CGRect(origin: .zero, size: size.add(CGSize(width: 1, height: 1)))
                        case .fit(let userSize):
                            let aspectWidth = userSize.width / symbol.size.width
                            let aspectHeight = userSize.height / symbol.size.height
                            let aspectRatio = min(aspectWidth, aspectHeight)
                            let fittedSize = CGSize(width: symbol.size.width * aspectRatio, height: symbol.size.height * aspectRatio)
                            frame = CGRect(origin: CGPoint(x: (size.width - fittedSize.width) / 2, y: (size.height - fittedSize.height) / 2), size: fittedSize)
                        case .size(let userSize):
                            // User set size
                            frame = CGRect(origin: CGPoint(x: (size.width - userSize.width ) / 2, y: (size.height - userSize.height) / 2),
                                           size: userSize)
                        case .intrinsic:
                            // Use the views intrinsic size and center it
                            frame = CGRect(origin: CGPoint(x: (size.width - symbol.size.width) / 2, y: (size.height - symbol.size.height) / 2),
                                           size: symbol.size)
                        }
                        
                        DispatchQueue.main.async {
                            // Set initial position
                            viewModel.layers[i].frame = frame
                        }
                        context.draw(symbol, in: frame.mul(offset))
                    }
                }
            }
            
        } symbols: {
            ForEach(viewModel.layers) { viewModel in
                if let clipFrame = viewModel.clipFrame {
                    viewBuilder(viewModel)
                    .mask {
                        GeometryReader { proxy in
                            let widthScale = proxy.size.width / viewModel.frame.width
                            let heightScale = proxy.size.height / viewModel.frame.height
                            clipShape(viewModel)
                                .offset(x: (clipFrame.origin.x - viewModel.frame.origin.x) * widthScale,
                                        y: (clipFrame.origin.y - viewModel.frame.origin.y) * heightScale)
                                .frame(width: clipFrame.width * widthScale,
                                       height: clipFrame.height * heightScale)
                        }
                    }
                    .tag(viewModel.id)
                } else {
                    viewBuilder(viewModel)
                        .tag(viewModel.id)
                }
            }
        }.onTapGesture {
            viewModel.select(nil)
        }
    }
    
    public var body: some View {
        ZStack {
            GeometryReader { geometry in
                canvas(originSize: geometry.size, renderSize: geometry.size) {
                    DispatchQueue.main.async {
                        if viewModel.size == nil {
                            viewModel.processRelativeLayers(size: geometry.size)
                        }
                        viewModel.size = geometry.size
                    }
                }
                
                ForEach($viewModel.layers) { $vm in
                    ControlHandle(viewModel: $vm, selected: viewModel.selected?.wrappedValue.id == vm.id, externalGeometry: geometry, overlayControls: overlayControls)
                }
                
                ForEach($viewModel.layers) { $vm in
                    if vm.selectable {
                        TapHandle(viewModel: $vm, externalGeometry: geometry) { val in
                            viewModel.select(val.id)
                        }
                    }
                }
                
                if let selected = viewModel.selected {
                    if viewModel.cropEnabled {
                        ClipHandle(selected: selected, externalGeometry: geometry) {
                            viewModel.undoCheckpoint()
                        }
                    } else {
                        if selected.wrappedValue.movable {
                            MoveHandle(selected: selected, externalGeometry: geometry) {
                                viewModel.undoCheckpoint()
                            }
                        }
                        
                        if selected.wrappedValue.resize != .disabled {
                            SizeHandle(selected: selected, externalGeometry: geometry) {
                                viewModel.undoCheckpoint()
                            }
                        }
                    }
                }
            }
        }
        .compositingGroup()
    }
    
    @MainActor
    func snapshot(to renderSize: CGSize?) -> UIImage? {
        guard let vmSize = viewModel.size else {
            return nil
        }
        let size = renderSize ?? vmSize
        
        let frameW = size.width > vmSize.width ? size.width : vmSize.width
        let frameH = size.height > vmSize.height ? size.height : vmSize.height
        let controller = UIHostingController(rootView: canvas(originSize: vmSize,
                                                              renderSize: size)
            .frame(width: frameW, height: frameH)
            .ignoresSafeArea())
        
        // An exported image has no device safe area. Lay out the host at the
        // requested canvas bounds before asking UIKit to draw its hierarchy.
        if #available(iOS 16.4, *) {
            controller.safeAreaRegions = []
        }
        let view = controller.view!
        view.bounds = CGRect(x: 0, y: 0, width: frameW, height: frameH)
        view.backgroundColor = .clear
        view.setNeedsLayout()
        view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
    }
}

