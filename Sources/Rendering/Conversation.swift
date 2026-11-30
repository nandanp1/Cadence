import Foundation

private struct ChatGeometry {
    var rows: [String]
    var width: Double
    var height: Double
    var card: Bool
    var font: Double
}

private struct BubbleKey: Hashable {
    let document: UUID
    let message, count, tracking: Int
    let notice, hasCard: Bool
}

extension StagePainter {
    private static var bubbleLayouts = [BubbleKey: ChatGeometry]()
    private func visibleCount(_ message: MessagePhrase) -> Int {
        var lo = 0, hi = message.words.count
        while lo < hi {
            let mid = (lo+hi)/2
            if message.words[mid].start <= time { lo = mid+1 } else { hi = mid }
        }
        return lo
    }

    private func bubbleGeometry(_ msg: MessagePhrase, count: Int, id: Int, notice: Bool) -> ChatGeometry {
        let motif = msg.motif
        let card = !notice && msg.text.count >= 9 && o.cards > 0 && motif != .none &&
            (id == 0 || id == 1 || Double((id*41)%100)/100 <= o.cards)
        let key = BubbleKey(document:scene.document.id,message:id,count:count,tracking:Int((o.spacing*20).rounded()),notice:notice,hasCard:card)
        if let hit = Self.bubbleLayouts[key] { return hit }
        let words = msg.words.isEmpty ? msg.text.split(whereSeparator: { $0.isWhitespace }).map(String.init) :
            msg.words.prefix(count).map(\.text)
        let font = notice ? 28.0 : 34.0, maxWidth = notice ? 480.0 : 444.0
        var rows = [String](), row = "", longest = 0.0, rowWidth = 0.0
        for token in words.suffix(54) {
            let span = (word(token,font,family:"System",weight:0.42)?.advance ?? 0.5)*font
            let space = row.isEmpty ? 0.0 : font*0.27
            if rowWidth+space+span > maxWidth && !row.isEmpty {
                rows.append(row); longest = max(longest,rowWidth); row = ""; rowWidth = 0
            }
            if !row.isEmpty { row += " "; rowWidth += font*0.27 }
            row += token; rowWidth += span
        }
        if !row.isEmpty { rows.append(row); longest = max(longest,rowWidth) }
        rows = Array(rows.suffix(4))
        let width = notice ? 560 : min(508,max(card ? 330 : 78,longest+48))
        let height = (notice ? 58.0 : 30.0) + font*1.17*Double(max(1,rows.count)) + (card ? 110 : 0)
        let layout=ChatGeometry(rows: rows,width: width,height: height,card: card,font: font)
        if Self.bubbleLayouts.count >= 320 { Self.bubbleLayouts.removeAll(keepingCapacity:true) }
        Self.bubbleLayouts[key]=layout
        return layout
    }

    func conversation(notification: Bool = false) {
        guard !plan.messages.isEmpty else { return }
        let current = plan.messageIndex(at: time)
        let nextID = (current ?? -1)+1
        let next = nextID < plan.messages.count ? plan.messages[nextID] : nil
        let typing = next.map { $0.start-time > 0 && $0.start-time < 0.95 } == true
        if let id = current, time-plan.messages[id].end > 4, !typing { return }
        var bottom = min(h/globalScale*0.29,164.0)
        if typing, let next {
            let p = motion == 0 ? 1 : ease((time-next.start+0.95)/0.20)
            let centerX = next.outgoing ? 223.0 : -223.0
            rect(centerX,bottom-22,92*p,45,opacity(pigment("#31333B"),p),radius: 23)
            for k in 0..<3 {
                let b = (1+sin(time*6*motion-Double(k)*0.9))*0.5
                dot(centerX+Double(k-1)*18,bottom-22-b*3*motion,9,opacity(pigment("#DADCE6"),0.35+0.52*b))
            }
            bottom -= 58*p
        }
        guard let id = current else { return }
        let minID = max(0,id-4)
        for j in stride(from: id,through: minID,by: -1) {
            let msg = plan.messages[j], count = visibleCount(msg)
            let read = o.receipts && !notification && msg.outgoing && j == id-1 && !plan.messages[id].outgoing
            if read { bottom -= 17 }
            let g = bubbleGeometry(msg,count: count,id: j,notice: notification)
            let dt = time-msg.start
            let entry = motion == 0 ? 1 : stageSpring(dt/0.46)
            var bubbleW = g.width, bubbleH = g.height
            if count>0 && motion>0 && time-msg.words[count-1].start < 0.19 {
                let old = bubbleGeometry(msg,count:count-1,id:j,notice:notification)
                let p = ease((time-msg.words[count-1].start)/0.19)
                bubbleW = mix(old.width,g.width,p); bubbleH = mix(old.height,g.height,p)
            }
            let side = msg.outgoing ? 1.0 : -1.0
            let x = notification ? 0 : side*(284-bubbleW/2)+side*(1-entry)*24
            let y = bottom-bubbleH/2+(1-entry)*31
            guard y+bubbleH/2 > -h/globalScale*0.51 else { break }
            let fade = max(0.18,1-Double(id-j)*0.22)*unit(0.35+0.65*entry)
            let saved = globalAlpha; globalAlpha *= fade
            let blue = pigment(o.bubbleHex), incoming = pigment("#303139")
            let bubble = notification ? pigment("#30303E",alpha:0.91) : msg.outgoing ? blue : incoming
            let left = x-bubbleW/2
            rect(x,y+4,bubbleW+2,bubbleH+3,pigment("#000000",alpha: 0.21),radius: 27)
            if notification {
                rect(x,y,bubbleW,bubbleH,bubble,radius:21)
            } else {
                // A single silhouette keeps the tail's alpha continuous with the body.
                mark(x+side*4,y,bubbleW+8,bubbleH,color:bubble,kind:msg.outgoing ? 4 : 3,radius:26)
            }
            if notification {
                dot(left+34,y-bubbleH/2+23,16,accent)
                text("CADENCE",x:left+49,y:y-bubbleH/2+23,size:15,color:pigment("#D1CED7"),family:"System Mono",weight:0.5,align:1)
            }
            if g.card {
                let progress = motion == 0 ? 1 : ease(dt/0.75)
                let cx=x, cy=y-bubbleH/2+57
                if msg.motif == .route || msg.motif == .place { mapPanel(x:cx,y:cy,width:bubbleW-16,height:96,progress:progress) }
                else { mediaPanel(msg.motif,x:cx,y:cy,width:bubbleW-16,height:96,progress:progress) }
            }
            let top = y-bubbleH/2+(notification ? 45 : 15)+(g.card ? 110 : 0)
            for (r,s) in g.rows.enumerated() {
                text(s,x:left+23,y:top+g.font*0.61+Double(r)*g.font*1.17,size:g.font,
                     color:pigment("#FFFFFF"),maxWidth:bubbleW-44,family:"System",weight:0.42,align:1)
            }
            if read || (j==id && msg.outgoing && o.receipts && !notification && count == msg.words.count) {
                text(read ? "Read" : "Delivered",x:x+bubbleW/2-7,y:bottom+15,size:16,color:pigment("#B5B6C0"),family:"System",weight:0.40,align:-1)
            }
            globalAlpha = saved
            bottom -= (bubbleH+15)*(motion == 0 ? 1 : ease(dt/0.25))
            if bottom < -h/globalScale*0.52 { break }
        }
    }

}
