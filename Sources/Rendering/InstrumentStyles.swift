import Foundation

extension StagePainter {
    func codeEditor(_ i: Int, icons: Bool) {
        guard let l = sample.lineIndex else { return }
        let border = pigment("#3E3D49"), bg = pigment("#181920"), dim = pigment("#898996")
        let purple = pigment("#C0A1FF"), mint = pigment("#A3E8C4"), gold = pigment("#EFC482")
        let ww = 835.0, hh = 330.0
        rect(0,6,ww+4,hh+4,pigment("#000000",alpha:0.30),radius:19)
        rect(0,0,ww+3,hh+3,border,radius:19)
        rect(0,0,ww,hh,bg,radius:17)
        rect(0,-hh/2+44,ww-2,1,border)
        for k in 0..<3 { dot(-ww/2+24+Double(k)*15,-hh/2+22,8,[pigment("#F57872"),gold,mint][k]) }
        text("score.cadence",x:0,y:-hh/2+22,size:16,color:dim,family:"System Mono",weight:0.42)
        let left = -ww/2+80, startY = -84.0
        let displayLines = Array(max(0,l-1)...min(scene.document.lines.count-1,l+1))
        for (offset,lineIndex) in displayLines.enumerated() {
            let y=startY+Double(offset)*68
            let number=String(format:"%02d",lineIndex+1)
            let selected=lineIndex==l
            if selected {
                rect(0,y,ww-5,53,pigment("#272735"))
                rect(-ww/2+2.3,y,3.8,53,accent)
            }
            text(number,x:-ww/2+23,y:y,size:18,color:dim,family:"System Mono",weight:0.40,align:1)
            let line=scene.document.lines[lineIndex]
            if selected {
                let visible=line.words.prefix { $0.start <= time }.map(\.text).joined(separator:" ")
                let chars = Array(visible)
                let current = plan.words[i].text
                let limit = Int(ceil(Double(current.count)*ease(sample.wordProgress*5.5)))
                let revealed = o.reducedMotion ? visible : String(chars.prefix(max(0,chars.count-current.count+limit)))
                let keyword = icons ? "draw(" : "emit("
                let prefix=text(keyword,x:left,y:y,size:27,color:purple,family:"System Mono",weight:0.46,align:1)
                let tail=String(revealed.suffix(31))
                let span=text("“"+tail,x:left+prefix+7,y:y,size:28,color:mint,maxWidth:510,family:"System Mono",weight:0.52,align:1)
                let cursor = 0.5+0.5*cos(time*5*motion)
                rect(left+prefix+span+14,y+1,3,30,opacity(gold,0.34+cursor*0.66))
                if icons, plan.motifs[i] != .none { motifIcon(plan.motifs[i],x:ww/2-48,y:y,size:39,color:gold,phase:time*motion) }
            } else {
                let content = lineIndex<l ? "emit(“"+line.text+"”)" : "// "+line.text
                text(content,x:left,y:y,size:24,color:opacity(lineIndex<l ? mint : dim,0.62),maxWidth:675,family:"System Mono",weight:0.43,align:1)
            }
        }
        rect(0,hh/2-29,ww-2,1,border)
        dot(-ww/2+24,hh/2-14,6,mint)
        text("PLAYHEAD",x:-ww/2+37,y:hh/2-14,size:12,color:dim,family:"System Mono",weight:0.40,align:1)
        text(String(format:"L%02d   %.2fs",l+1,time),x:ww/2-22,y:hh/2-14,size:12,color:dim,family:"System Mono",weight:0.43,align:-1)
    }

    func informationCard(_ style: MotionStyle, _ i: Int) {
        guard let l=sample.lineIndex else { return }
        let line=scene.document.lines[l]
        let elapsed=max(0,time-line.start)
        let routeProgress = unit(elapsed/max(0.2,line.end-line.start))
        let xx = (1-stageSpring(elapsed/0.55))*30*motion
        if style == .maps {
            let width = 628.0, height = 357.0
            rect(xx,4,width+3,height+4,pigment("#050809"),radius:24)
            rect(xx,0,width,height,pigment("#19272B"),radius:24)
            mapPanel(x:xx,y:-51,width:width-20,height:height-119,progress:0.20+0.80*routeProgress)
            rect(xx-width/2+28,121,5,64,pigment("#8BD4C5"),radius:2.5)
            text("LYRIC ROUTE",x:xx-width/2+50,y:100,size:14,color:pigment("#9AB6B1"),family:"System Mono",weight:0.56,align:1)
            let visible=line.words.prefix { $0.start<=time }.map(\.text).joined(separator:" ")
            text(visible,x:xx-width/2+50,y:137,size:34,color:pigment("#E8F8EF"),maxWidth:width-103,family:"System",weight:0.64,align:1)
        } else {
            let paper=pigment("#EAE8D7"), dark=pigment("#243329"), green=pigment("#A7D2A2")
            rect(xx,0,465,390,paper,radius:12,rotation:-0.015)
            let left=xx-191
            motifIcon(.money,x:left+23,y:-145,size:43,color:dark,phase:time*motion)
            text("LYRIC TRANSFER",x:left+60,y:-145,size:18,color:dark,family:"System Mono",weight:0.64,align:1)
            rect(xx,-101,385,1.8,opacity(dark,0.48))
            text(plan.words[i].text,x:xx,y:-27,size:83,color:dark,maxWidth:365,family:"System",weight:0.78)
            for k in 0..<29 { rect(left+Double(k)*13.5,45,7,1.7,opacity(dark,0.5)) }
            text("PHRASE",x:left,y:76,size:15,color:dark,family:"System Mono",weight:0.5,align:1)
            text(String(format:"%03d",l+1),x:xx+190,y:76,size:21,color:dark,family:"System Mono",weight:0.6,align:-1)
            rect(xx,137,383,56,green,radius:8)
            text(line.text,x:xx,y:137,size:24,color:dark,maxWidth:350,family:"System",weight:0.54)
        }
    }
}
