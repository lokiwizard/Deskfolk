import AppKit
import SwiftUI
import ImageIO

enum PortraitStyle: String, CaseIterable {
    case portrait, anime, ghibli, cel, conan, story, woodland, pixel

    var title: String {
        switch self {
        case .portrait: return L("人物")
        case .anime: return L("动漫")
        case .ghibli: return L("吉卜力风")
        case .cel: return L("赛璐璐")
        case .conan: return L("柯南风")
        case .story: return L("日系绘本")
        case .woodland: return L("森林动物")
        case .pixel: return L("像素人物")
        }
    }

    static let count = 27

    var labels: [String] {
        switch self {
        case .portrait: return ["短发 · 陶红","卷发 · 鼠尾草","高髻 · 杏黄","便帽 · 雾蓝","圆镜 · 米白","银发 · 丁香","长辫 · 珊瑚","针织帽 · 沙金","条纹衫 · 水青"]
        case .anime: return ["蓝发短发","赤发少年","紫发圆镜","银发高领","铜色短发","黑卷发","低马尾","浅金短发","围巾方镜"]
        case .ghibli: return ["绿衣短发","蓝衫卷发","秋色围巾","蓬松黑卷","栗色长辫","麦色草帽","飞行夹克","姜色短发","淡紫上衣"]
        case .cel: return ["青色短发","赭色帽檐","品红卷发","白色背头","黑色直发","绯红发髻","薄荷波波头","紫色短发","金色发带"]
        case .conan: return [
            "姜黄色外套", "藏蓝领带", "栗色波浪发", "编发金耳坠",
            "圆框眼镜", "立领风衣", "珍珠耳钉", "卷发灰马甲",
            "象牙白高领", "靛蓝碎发", "高马尾蓝衬衫", "银发长耳坠",
            "短卷发西装", "长发淡紫针织衫", "方镜细领带", "珊瑚色上衣",
            "米色开襟衫", "梳背头西装", "奶油色发箍", "琥珀色毛衣",
            "深蓝贝雷帽", "侧分短发圆耳环", "铜色长发", "高束卷发",
            "雀斑卷发", "藏蓝层次长发", "银发墨绿西装"
        ]
        case .story: return ["珊瑚短发","柠檬圆镜","橙色衣领","奶油头巾","双丸子头","薄荷眼镜","雪白短发","红色贝雷帽","松辫围巾"]
        case .woodland: return ["赤狐","猫头鹰","白兔","獾","小熊猫","奶牛猫","棕熊","翠鸟","梅花鹿"]
        case .pixel: return ["靛蓝短发","金色圆镜","绿色便帽","银色卷发","深色胡须","红发辫","酒红头巾","黑色寸头","蓝绿眼镜"]
        }
    }

    func key(_ index: Int) -> String { rawValue + ":" + String(format:"%02d", index + 1) }
}

enum Portraits {
    private static let studio = load("StudioPortraits")
    private static let anime = load("AnimePortraits")
    private static let ghibli = load("YoungPortraits")
    private static let cel = load("CelPortraits")
    private static let conan = load("ConanPortraits")
    private static let story = load("StoryPortraits")
    private static let woodland = load("WoodlandPortraits")
    private static let pixel = load("PixelPortraits")
    private static func load(_ fileName:String, columns:Int = 3)->[NSImage] {
        guard let file=Bundle.main.url(forResource:fileName,withExtension:"png"),
              let source=CGImageSourceCreateWithURL(file as CFURL,nil),
              let atlas=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:columns*256, kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else{return []}
        return (0..<(columns*3)).compactMap{index in
            let x=index%columns,y=index/columns
            let l=x*atlas.width/columns,r=(x+1)*atlas.width/columns,t=y*atlas.height/3,b=(y+1)*atlas.height/3
            guard let cropped=atlas.cropping(to:CGRect(x:l+1,y:t+1,width:r-l-2,height:b-t-2)) else{return nil}
            return NSImage(cgImage:cropped,size:NSSize(width:128,height:128))
        }
    }
    private static let extraCache = NSCache<NSString, NSArray>()

    static func image(_ key:String?)->NSImage? {
        guard let key, key.utf8.count < 16, let split = key.firstIndex(of:":"),
              let style = PortraitStyle(rawValue:String(key[..<split])),
              let number = Int(key[key.index(after:split)...]), (1...PortraitStyle.count).contains(number) else { return nil }
        if number > 9 {
            let name = style.rawValue + "-additional"
            let extras: [NSImage]
            if let cached = extraCache.object(forKey:name as NSString) as? [NSImage] { extras = cached }
            else {
                extras = load(name, columns:6)
                extraCache.setObject(extras as NSArray, forKey:name as NSString)
            }
            return extras.indices.contains(number-10) ? extras[number-10] : nil
        }
        let images: [NSImage]
        switch style {
        case .portrait: images = studio
        case .anime: images = anime
        case .ghibli: images = ghibli
        case .cel: images = cel
        case .conan: images = conan
        case .story: images = story
        case .woodland: images = woodland
        case .pixel: images = pixel
        }
        return images.indices.contains(number-1) ? images[number-1] : nil
    }
}
struct ProviderMark:View {
    @Environment(\.colorScheme) private var scheme
    let provider:String
    var size:CGFloat=22
    private static let cache=NSCache<NSString,NSImage>()
    private func asset(_ name:String)->NSImage?{
        if let image=Self.cache.object(forKey:name as NSString){return image}
        guard let url=Bundle.main.url(forResource:name,withExtension:"png",subdirectory:"Providers"),let image=NSImage(contentsOf:url) else{return nil}
        Self.cache.setObject(image,forKey:name as NSString);return image
    }
    var body:some View {
        let variant=(scheme == .dark && ["codex","opencode"].contains(provider)) ? provider+"-dark" : provider
        Group{
            if let image=asset(variant){Image(nsImage:image).resizable().interpolation(.high).scaledToFit()}
            else{Text(String(provider.prefix(1)).uppercased()).font(.system(size:size*0.62,weight:.bold))}
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}
struct AvatarPalette:View {
    @EnvironmentObject var store:Workspace
    let provider:String;@Binding var value:String
    @State private var section = PortraitStyle.portrait
    var choose:(String)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:13){
            Text(L("选择头像")).officeFont(.headline)
            Picker(L("头像类别"),selection:$section) {
                ForEach(PortraitStyle.allCases, id: \.self) { style in Text(style.title).tag(style) }
            }.pickerStyle(.menu)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(60)),count:4),spacing:7) {
                        ForEach(0..<PortraitStyle.count,id:\.self) { i in
                            let key = section.key(i)
                            let label = i < section.labels.count ? L(section.labels[i]) : LF("%@头像 %ld",section.title,i+1)
                            choice(key,label:label,size:54).id(key)
                        }
                    }.padding(.vertical,2)
                }.frame(height:240)
                .onAppear { scroll.scrollTo(value,anchor:.center) }
                .onChange(of:section) { _,style in
                    scroll.scrollTo(value.hasPrefix(style.rawValue+":") ? value : style.key(0),anchor:.center)
                }
            }
            Divider()
            Button{do{if let picture=try selectAvatar(){choose(picture)}}catch{store.error=error.localizedDescription}}label:{Label(L("从 Mac 选择图片…"),systemImage:"photo.on.rectangle")}.buttonStyle(.plain)
        }.padding(14).frame(width:306)
         .onAppear {
             if let prefix = value.split(separator:":",maxSplits:1).first,
                let style=PortraitStyle(rawValue:String(prefix)) { section = style }
         }
    }
    private func choice(_ key:String,label:String,size:CGFloat)->some View {
        Button{choose(key)}label:{MemberIcon(provider:provider,avatar:key,size:size).padding(3)
            .overlay(Circle().strokeBorder(value==key ? Office.accent:.clear,lineWidth:2))}.buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityAddTraits(value==key ? [.isSelected]:[])
    }
}

struct GroupFace:View {
    let room:Room;let size:CGFloat
    var body:some View{
        let faces=room.faces ?? []
        let shape=RoundedRectangle(cornerRadius:size*0.23,style:.continuous)
        ZStack{
            shape.fill(Office.rail)
            if faces.isEmpty{Image(systemName:room.isClosed ? "archivebox":"person.2").foregroundStyle(.secondary)}
            else if faces.count==1{MemberIcon(provider:faces[0].provider,avatar:faces[0].avatar,size:size*0.84)}
            else{
                let side=size*0.43
                ForEach(faces.indices,id:\.self){i in
                    MemberIcon(provider:faces[i].provider,avatar:faces[i].avatar,size:side)
                        .offset(x:(i%2==0 ? -1:1)*size*0.225,y:faces.count==2 ? 0:(i<2 ? -1:1)*size*0.225)
                }
            }
        }.frame(width:size,height:size).clipShape(shape).accessibilityHidden(true)
    }
}
