import Foundation

extension StagePainter {
    /// Every sign is drawn from paths in a one-unit design grid. No network artwork is needed.
    func motifIcon(_ motif: LyricMotif, x: Double, y: Double, size s: Double, color: Ink, phase: Double) {
        func line(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ t: Double = 0.075) {
            segment(x+ax*s,y+ay*s,x+bx*s,y+by*s,s*t,color)
        }
        func disc(_ ax: Double, _ ay: Double, _ d: Double) { dot(x+ax*s,y+ay*s,d*s,color) }
        func path(_ coordinates: [(Double,Double)], _ t: Double = 0.075) {
            for (a,b) in zip(coordinates,coordinates.dropFirst()) { line(a.0,a.1,b.0,b.1,t) }
        }
        switch motif {
        case .route, .place:
            path([(-0.43,0.36),(-0.26,0.1),(0,0.1),(0.16,-0.2),(0.38,-0.2)])
            disc(-0.43,0.36,0.15); disc(0.38,-0.20,0.25)
        case .phone:
            path([(-0.30,-0.45),(-0.44,-0.29),(-0.36,-0.08),(-0.16,0.18),(0.12,0.37),(0.32,0.42),(0.45,0.26),(0.23,0.07),(0.08,0.16),(-0.12,0.01),(-0.23,-0.16),(-0.12,-0.29),(-0.30,-0.45)],0.10)
        case .money:
            for i in 0..<3 {
                let yy = Double(i)*0.15
                mark(x,y+s*(0.08+yy),s*0.82,s*0.29,color: color,kind: 2)
                if i<2 { rect(x,y+s*(0.16+yy),s*0.73,s*0.028,pigment("#171118")) }
            }
            mark(x,y-s*0.05,s*0.74,s*0.30,color: color,kind: 2,rotation: -0.16)
        case .time:
            let n = 20
            for i in 0..<n {
                let a = Double(i)*2 * .pi/Double(n), b = Double(i+1)*2 * .pi/Double(n)
                line(cos(a)*0.43,sin(a)*0.43,cos(b)*0.43,sin(b)*0.43,0.06)
            }
            line(0,0,0,-0.26); line(0,0,cos(phase*0.55)*0.27,sin(phase*0.55)*0.27)
        case .photograph:
            path([(-0.42,-0.30),(0.42,-0.30),(0.42,0.35),(-0.42,0.35),(-0.42,-0.30)])
            path([(-0.37,0.27),(-0.1,-0.03),(0.12,0.15),(0.22,0.07),(0.38,0.26)])
            disc(0.18,-0.12,0.13)
        case .weather:
            path([(-0.41,0.15),(-0.47,0.02),(-0.4,-0.1),(-0.28,-0.13),(-0.18,-0.30),(0.04,-0.34),(0.23,-0.21),(0.26,-0.08),(0.41,-0.04),(0.46,0.07),(0.38,0.16),(-0.41,0.15)])
            for i in 0..<3 { let xx = Double(i)*0.20-0.19; line(xx,0.26,xx-0.07,0.38,0.045) }
        case .music, .wave:
            for i in 0..<7 {
                let xx = Double(i)*0.13-0.39
                let hh = 0.12+0.26*abs(sin(Double(i)*1.23+phase))
                line(xx,-hh,xx,hh,0.074)
            }
        case .love:
            path([(0,0.4),(-0.39,0.04),(-0.44,-0.13),(-0.34,-0.30),(-0.17,-0.32),(0,-0.17),(0.17,-0.32),(0.35,-0.30),(0.44,-0.12),(0.38,0.05),(0,0.4)],0.105)
        case .light:
            path([(-0.03,-0.49),(-0.38,0.02),(-0.06,0.02),(-0.14,0.47),(0.41,-0.13),(0.09,-0.12),(0.20,-0.49),(-0.03,-0.49)],0.07)
        case .orbit:
            disc(0,0,0.49)
            for i in 0..<24 {
                let a = Double(i)*2 * .pi/24, b = Double(i+1)*2 * .pi/24
                line(cos(a)*0.48+sin(a)*0.08, sin(a)*0.16-cos(a)*0.22,
                     cos(b)*0.48+sin(b)*0.08, sin(b)*0.16-cos(b)*0.22,0.055)
            }
        case .none: break
        }
    }

    func mapPanel(x: Double, y: Double, width: Double, height: Double, progress: Double) {
        let dark = pigment("#253A3F"), roads = pigment("#466063"), major = pigment("#7D8D81")
        rect(x,y,width,height,dark,radius: 13)
        // Roads are clipped to the card interior before drawing.
        func road(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ thickness: Double, _ c: Ink) {
            segment(x+(ax-0.5)*(width-18),y+(ay-0.5)*(height-12),
                    x+(bx-0.5)*(width-18),y+(by-0.5)*(height-12),thickness,c)
        }
        // Three street grids meet at an arterial. Block sizes and park plots are illustrative.
        for block in 0..<27 {
            let col=Double(block%9), row=Double(block/9)
            let nx=0.073+col*0.104, ny=0.15+row*0.32
            let kind=(block*13+3)%11
            let land = kind < 3 ? pigment("#3C6553") : kind < 7 ? pigment("#30474D") : pigment("#3B4B50")
            rect(x+(nx-0.5)*width,y+(ny-0.5)*height,width*0.074,height*0.18,land,
                 radius:3,rotation:col<4 ? -0.11 : col<7 ? 0.15 : -0.19)
            if kind == 1 {
                for q in 0..<4 { dot(x+(nx-0.5)*width+Double(q-2)*4,y+(ny-0.5)*height+Double(q%2)*3,4,pigment("#4D735E")) }
            }
        }
        for k in 0..<10 {
            let u=(Double(k)+0.44)/10
            let bend = u < 0.44 ? -0.035 : u < 0.73 ? 0.038 : -0.048
            road(u,0,u+bend,0.48,1.9,roads)
            road(u+bend,0.48,min(0.998,max(0.002,u+bend*2.3)),1,2.2,roads)
        }
        for k in 1...3 {
            let v=Double(k)*0.245
            road(0,v,0.37,v+0.055,2.4,roads)
            road(0.37,v+0.055,0.69,v-0.085,2.4,roads)
            road(0.69,v-0.085,1,v-0.029,2.4,roads)
        }
        road(0,0.82,0.49,0.44,5,major); road(0.49,0.44,1,0.22,5,major)
        road(0.70,0.02,0.73,0.35,3.6,major); road(0.73,0.35,0.88,0.98,3.6,major)
        let path = [(0.12,0.76),(0.25,0.55),(0.47,0.62),(0.63,0.30),(0.83,0.38)]
        let blue = pigment("#69D8FF"), route = unit(progress)*4
        for k in 0..<4 {
            let f = unit(route-Double(k)), a = path[k], b = path[k+1]
            if f>0 { road(a.0,a.1,mix(a.0,b.0,f),mix(a.1,b.1,f),4.6,blue) }
        }
        let d = x+0.33*(width-18), e = y-0.12*(height-12)
        dot(d,e,16,pigment("#F58C70")); dot(d,e,5,pigment("#432825"))
        dot(x-0.38*(width-18),y+0.26*(height-12),13,pigment("#FFFFFF"))
        dot(x-0.38*(width-18),y+0.26*(height-12),8,blue)
    }
}
