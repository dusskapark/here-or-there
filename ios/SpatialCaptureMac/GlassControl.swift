import SwiftUI

/// One moving native lens. The track stays flat so glass never blurs a second
/// copy of itself. The labels remain outside the optical effect.
struct GlassChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value,String,String)]
    var height: CGFloat = 42
    var typeSize: CGFloat = 16
    @Namespace private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover: Value?

    var body: some View {
        HStack(spacing:0) {
            ForEach(options,id:\.0) { value,label,symbol in
                let selected = selection == value
                Button {selection = value} label: {
                    HStack(spacing:8) {
                        if !symbol.isEmpty {Image(systemName:symbol).font(.system(size:typeSize+1))}
                        Text(label).lineLimit(1).minimumScaleFactor(0.82)
                    }
                    .font(.system(size:typeSize,weight:selected ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(selected || hover == value ? 1 : 0.84))
                    .frame(maxWidth:.infinity).frame(height:height-8)
                    .contentShape(Capsule())
                    .background {
                        if selected {
                            lens.matchedGeometryEffect(id:"current",in:motion)
                        } else if hover == value {
                            Capsule().fill(.white.opacity(0.06))
                        }
                    }
                }
                .buttonStyle(.plain).onHover {over in hover = over ? value : (hover == value ? nil : hover)}
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(4)
            .background(Capsule().fill(solid ? Color(white:0.19) : .white.opacity(0.065)))
            .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.55 : 0.16),lineWidth:1))
            .animation(reduceMotion ? nil : .snappy(duration:0.26),value:selection)
            .accessibilityElement(children:.contain).accessibilityLabel(title)
    }

    @ViewBuilder private var lens: some View {
        if #available(macOS 26.0,*), !solid {
            Capsule().fill(.clear)
                .glassEffect(.clear.tint(.white.opacity(contrast == .increased ? 0.32 : 0.14)).interactive(),in:.capsule)
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.20),lineWidth:0.8).allowsHitTesting(false)
                }
                .shadow(color:.black.opacity(0.20),radius:3,y:2)
        } else {
            Capsule().fill(Color(white:0.39)).overlay(Capsule().strokeBorder(.white.opacity(0.35)))
        }
    }
}

struct StudioIcon: View {
    let title, symbol: String
    var size: CGFloat = 18
    let action: () -> Void
    @State private var hovering = false
    init(_ title:String,_ symbol:String, size:CGFloat = 18, action:@escaping ()->Void) {
        self.title = title; self.symbol = symbol; self.size = size; self.action = action
    }
    var body: some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size,weight:.medium))
                .frame(width:34,height:34).contentShape(Circle())
                .background(.white.opacity(hovering ? 0.12 : 0),in:Circle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).onHover {hovering = $0}
    }
}
