import Foundation

extension StagePainter {
    func otherStyle(_ style: MotionStyle, _ i: Int) {
        switch style {
        case .constellation, .branches, .web: network(style, i)
        case .orbital, .ship, .tunnel: perspective(style, i)
        case .codestyle, .codestyleVisual: codeEditor(i, icons: style == .codestyleVisual)
        case .maps, .transactions: informationCard(style, i)
        case .editorial, .collage, .comicMotion: printLayout(style, i)
        case .glass, .liquidChrome, .elasticType, .minimalCinema, .visual: soloType(style, i)
        default: lensStack(i, illustrations: false)
        }
    }

    private func network(_ style: MotionStyle, _ i: Int) {
        let t = time * o.speed * motion
        let sky = pigment("#ADD9F0"), green = pigment("#DAE5A6"), web = pigment("#C3B2E5")
        let theme = style == .constellation ? sky : style == .branches ? green : web
        let f = ease(sample.wordProgress)
        let phrase = sample.lineIndex ?? 0
        let camera = o.camera*motion
        let sway = sin(t*0.18)*16*camera
        let cx = -38+sway, cy = 12+cos(t*0.21)*12*camera
        if style == .constellation {
            for k in 0..<74 {
                let x = Double((k*233+41)%1051)-525
                let y = Double((k*k*13+7*k+13)%663)-332
                let z = Double((k*23)%19)/19
                let v = z*0.33+0.18
                let xx = x+sway*z, yy = y+sin(t*0.11+z)*8
                dot(xx,yy,1.2+z*3.0,opacity(theme,v))
                if k.isMultiple(of: 17) {
                    segment(xx-5,yy,xx+5,yy,1,opacity(theme,0.55))
                    segment(xx,yy-5,xx,yy+5,1,opacity(theme,0.55))
                }
            }
        }
        if style == .web {
            let n = 10, rotation = t*0.018*camera
            func point(_ index: Int, _ radius: Double) -> (Double,Double) {
                let a = Double(index)*2 * .pi/Double(n)+rotation
                return (cx+cos(a)*radius*1.63,cy+sin(a)*radius)
            }
            for k in 0..<n {
                let far=point(k,285)
                segment(cx,cy,far.0,far.1,1.8,opacity(theme,0.35))
                for r in 1...6 {
                    let radius = Double(r)*45
                    let a = point(k,radius), b = point(k+1,radius)
                    let x = (a.0+b.0)/2*0.91, y = (a.1+b.1)/2*0.91
                    segment(a.0,a.1,x,y,1.35,opacity(theme,0.24))
                    segment(x,y,b.0,b.1,1.35,opacity(theme,0.24))
                }
            }
        }
        var nodes: [(Double,Double)] = [(-376,96),(-235,-90),(-134,108),(0,0),(133,-106),(252,95),(357,-68)]
        if style == .branches { nodes = [(-426,184),(-309,94),(-171,63),(-38,0),(116,-48),(253,-85),(394,-152)] }
        for k in nodes.indices {
            nodes[k].0 += sway * (Double(k)-3)*0.12
            nodes[k].1 += sin(t*0.24+Double(k))*8*camera
        }
        for k in 1..<nodes.count {
            let a=nodes[k-1], b=nodes[k]
            let progress = k == 4 ? f : 1
            let c = (mix(a.0,b.0,progress),mix(a.1,b.1,progress))
            let tint = opacity(theme, k > 4 ? 0.15 : 0.62)
            if style == .branches {
                let bend = (mix(a.0,c.0,0.55),a.1+(c.1-a.1)*0.14)
                segment(a.0,a.1,bend.0,bend.1,3,tint); segment(bend.0,bend.1,c.0,c.1,2,tint)
                let sign = k.isMultiple(of: 2) ? -1.0 : 1.0
                for q in 1...3 {
                    let px = mix(a.0,bend.0,Double(q)/3), py = mix(a.1,bend.1,Double(q)/3)
                    segment(px,py,px+19,py-31*sign,1.6,opacity(theme,0.48))
                    segment(px+19,py-31*sign,px+40,py-40*sign,1.0,opacity(theme,0.36))
                    mark(px+42,py-42*sign,14,5,color:opacity(theme,0.58),kind:2,rotation:-0.7*sign)
                }
            } else { segment(a.0,a.1,c.0,c.1,1.5,tint) }
        }
        for k in nodes.indices {
            let p=nodes[k], j = i+k-3
            guard plan.words.indices.contains(j) else { continue }
            dot(p.0,p.1,k==3 ? 29 : 13,opacity(theme,k==3 ? 0.15 : 0.10))
            dot(p.0,p.1,k==3 ? 9 : 4,theme)
            let size = k==3 ? 86.0 : 25.0
            text(plan.words[j].text,x:p.0,y:p.1+(k==3 ? -55 : (k.isMultiple(of:2) ? 24 : -24)),
                 size:size,color:k==3 ? pigment("#F6F2E6") : opacity(theme,0.72),maxWidth:k==3 ? 360 : 141,
                 family:style == .branches ? "Georgia" : "System",weight:k==3 ? 0.5 : 0.43,
                 lens:k==3 ? 0.12*o.distortion : 0)
        }
        if style == .constellation {
            text(String(format:"%02d · %02d",phrase+1,i+1),x:nodes[3].0,y:nodes[3].1+24,size:14,color:opacity(theme,0.6),family:"System Mono")
        }
    }

    private func perspective(_ style: MotionStyle, _ i: Int) {
        let t = time*motion*o.speed, p=sample.wordProgress, camera=o.camera*motion
        if style == .ship {
            let horizon = -82.0+sin(t*0.25)*9*camera
            let light = pigment("#99B7D3")
            for k in -8...8 {
                let x=Double(k)*103
                segment(x*0.10-84,horizon,x*1.2,-horizon+182,1.3,opacity(light,0.34))
            }
            for k in 0..<9 {
                let d = pow((Double(k)+t.truncatingRemainder(dividingBy:1))/9,1.7)
                let y = horizon+d*395
                segment(-545,y+24,545,y-32,1.25,opacity(light,0.28))
            }
            for n in stride(from:3,through:0,by:-1) {
                let j=i+n
                guard plan.words.indices.contains(j) else { continue }
                let z=Double(n)+0.20*(1-p)
                let size=158/(1+z*0.9)
                text(plan.words[j].text,x:-26+z*60,y:93-z*67,size:size,color:opacity(n==0 ? ink:light,1/(1+z*0.48)),
                     maxWidth:740/(1+z*0.3),rotation:-0.10,arch:-0.18*z,slant:-0.9*o.perspective,stretch:1/(1+z*0.12),focus:z*o.blur*2.8)
            }
        } else if style == .tunnel {
            let phase = Double(i)+p
            for k in (1...9).reversed() {
                let z = Double(k)-phase.truncatingRemainder(dividingBy:1)
                let r = 470/(1+z*0.55), cy = -10+sin(t*0.27+z*0.4)*12*camera
                let a=opacity(ink,0.5/(1+z*0.20))
                segment(-r,cy-r*0.58,r,cy-r*0.58,2,a); segment(-r,cy+r*0.58,r,cy+r*0.58,2,a)
                segment(-r,cy-r*0.58,-r,cy+r*0.58,2,a); segment(r,cy-r*0.58,r,cy+r*0.58,2,a)
            }
            let sz = 137+28*ease(p)*motion
            text(plan.words[i].text,x:0,y:7,size:sz,color:active,maxWidth:768,lens:0.7*o.distortion,arch:-0.30*o.perspective)
        } else {
            let phase = (time-plan.words[i].start)/max(0.15,plan.words[i].end-plan.words[i].start)
            for k in 0..<58 {
                let a = Double(k)/57*2 * .pi
                let b = Double(k+1)/57*2 * .pi
                segment(cos(a)*358,sin(a)*98-cos(a)*41,cos(b)*358,sin(b)*98-cos(b)*41,1.5,opacity(ink,0.30))
            }
            for n in -3...3 where n != 0 && plan.words.indices.contains(i+n) {
                let a = Double(n)*0.84 - phase*0.19*motion
                let z = 0.5 + 0.5*cos(a)
                text(plan.words[i+n].text,x:sin(a)*353,y:-cos(a)*98-sin(a)*41,size:25+16*z,color:opacity(ink,0.25+z*0.48),maxWidth:130,rotation:0.10*sin(a),focus:(1-z)*o.blur*4)
            }
            text(plan.words[i].text,x:0,y:8,size:130,color:active,maxWidth:600,lens:0.3*o.distortion,arch:0.15*sin(t))
        }
    }
}
