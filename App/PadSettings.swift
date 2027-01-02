import SwiftUI
import GarlicCore

/// One line on the left of the settings.
struct SettingsLine:Identifiable {
    let page:SettingsPage
    let title:LocalizedStringKey
    let symbol:String
    var value=""
    var id:SettingsPage {page}
}
struct SettingsBlock:Identifiable {
    let id:String
    let title:LocalizedStringKey
    let lines:[SettingsLine]
}
/// Settings the way iPad shows them: the list on the left, the page on the right.
struct PadSettingsFrame<Page:View>:View {
    @AppStorage("privacyMode") private var privacyMode=false
    let blocks:[SettingsBlock]
    let page:SettingsPage
    let look:PadLook
    /// Opened for this page, so a narrow window starts with it and not with the list.
    var showsPage=false
    /// The page has its own way back to the one before it.
    var deep=false
    let choose:(SettingsPage)->Void
    let back:()->Void
    @ViewBuilder let content:()->Page
    @State private var width:CGFloat=1000
    /// In a narrow window the page takes the place of the list.
    @State private var opened=false
    private var narrow:Bool {width<720}
    private func name(_ line:SettingsLine)->some View {Text(line.title).font(.subheadline).foregroundStyle(Color.primary).lineLimit(1)}
    private func line(_ line:SettingsLine)->some View {
        let on=line.page==page && !narrow
        return Button {choose(line.page);opened=true} label:{
            HStack(spacing:13) {
                Image(systemName:line.symbol).font(.system(size:16,weight:.regular)).foregroundStyle(on ? Color.primary : Color.secondary).frame(width:22).accessibilityHidden(true)
                // The name comes first. What it is set to only shows when both fit.
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8) {name(line);Spacer(minLength:0);Text(verbatim:line.value).font(.footnote).foregroundStyle(.secondary).lineLimit(1)}
                    name(line).minimumScaleFactor(0.8).frame(maxWidth:.infinity,alignment:.leading)
                }
            }.padding(.horizontal,14).frame(minHeight:40).background {if on {RoundedRectangle(cornerRadius:Corner.row).fill(look.soft)}}.contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var privacy:some View {
        Toggle(isOn:$privacyMode) {
            HStack(spacing:13) {
                Image(systemName:"eye.slash").font(.system(size:16)).foregroundStyle(.secondary).frame(width:22).accessibilityHidden(true)
                Text("Privacy Mode").font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
            }
        }.controlSize(.mini).tint(look.accent).padding(.leading,14).padding(.trailing,12).frame(minHeight:40)
    }
    private var list:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                Button(action:back) {
                    HStack(spacing:7) {
                        Image(systemName:"chevron.left").font(.system(size:15,weight:.medium))
                        Text("Games").font(.callout)
                    }.foregroundStyle(.secondary).padding(.horizontal,12).frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command)
                Text("Settings").font(.title.weight(.semibold)).padding(.horizontal,14).padding(.bottom,2).accessibilityAddTraits(.isHeader)
                ForEach(blocks) {block in
                    Text(block.title).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal,14).padding(.top,14).padding(.bottom,4).accessibilityAddTraits(.isHeader)
                    ForEach(block.lines) {item in line(item)}
                    if block.id=="accounts" {privacy}
                }
            }.padding(.horizontal,16).padding(.top,16).padding(.bottom,24)
        }.scrollIndicators(.hidden)
    }
    private var shown:some View {
        VStack(spacing:0) {
            if narrow && !deep {
                HStack {
                    Button {opened=false} label:{
                        HStack(spacing:7) {Image(systemName:"chevron.left").font(.system(size:15,weight:.medium));Text("Settings").font(.callout)}
                            .foregroundStyle(.secondary).frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Spacer(minLength:0)
                }.padding(.horizontal,20).padding(.top,8)
            }
            content().frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    var body:some View {
        HStack(spacing:0) {
            if !narrow || !opened {list.frame(maxWidth:narrow ? .infinity : min(330,max(270,width*0.3))).background(look.raised.ignoresSafeArea())}
            if !narrow || opened {shown}
        }
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .onAppear {if showsPage {opened=true}}
        .onChange(of:page) {_,_ in opened=true}
    }
}
/// A rounded group of settings on the right.
struct SettingCard<Content:View>:View {
    let look:PadLook
    @ViewBuilder let content:()->Content
    var body:some View {
        VStack(spacing:0,content:content).background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised)).clipShape(RoundedRectangle(cornerRadius:Corner.card))
    }
}
struct SettingRow<End:View>:View {
    let title:LocalizedStringKey
    var detail:LocalizedStringKey?
    let look:PadLook
    var first=false
    @ViewBuilder let end:()->End
    var body:some View {
        HStack(spacing:16) {
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.callout).foregroundStyle(Color.primary)
                if let detail {Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)}
            }
            Spacer(minLength:8)
            end()
        }
        .padding(.horizontal,18).padding(.vertical,8).frame(minHeight:56).contentShape(Rectangle())
        .overlay(alignment:.top) {if !first {Rectangle().fill(look.line).frame(height:1).padding(.horizontal,18)}}
    }
}
/// The value of a setting and the arrow to its page.
struct SettingValue:View {
    let value:String
    var body:some View {
        HStack(spacing:10) {
            Text(verbatim:value).font(.subheadline).lineLimit(1)
            Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).accessibilityHidden(true)
        }.foregroundStyle(.secondary)
    }
}
/// The room every settings page of the iPad has around it.
struct SettingsColumn<Content:View>:View {
    let title:LocalizedStringKey
    let look:PadLook
    @ViewBuilder let content:()->Content
    @State private var width:CGFloat=860
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22,content:content).frame(maxWidth:860,alignment:.leading).padding(.horizontal,width<560 ? 18 : 40).padding(.top,14).padding(.bottom,40).frame(maxWidth:.infinity)
        }
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .background(look.ground.ignoresSafeArea()).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
