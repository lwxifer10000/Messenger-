import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';

enum BackdropArt {
  aurora('artSky', 0xff13d7ab, 0xff8069fa),
  pulse('artNeon', 0xffff5693, 0xff6a69ff),
  sakura('artSakura', 0xffff91ba, 0xff8857de),
  peaks('artMoon', 0xffffb664, 0xff5559ce),
  love('artLove', 0xffff7097, 0xffce507b),
  candy('artCandy', 0xff63eced, 0xfffd83dd),
  lagoon('artOcean', 0xff2ae5e2, 0xff3541fa, 0),
  berry('artPop', 0xfffd634f, 0xffb03cff, 0),
  carbon('artCarbon', 0xff8a919c, 0xff364254, 0),
  slate('artSlate', 0xff7392a8, 0xff243457, 0),

  linen('artLinen', 0xffF6BF90, 0xff98586E, 0),
  jade('artJade', 0xff68EDCA, 0xff154762, 0),
  dune('artDune', 0xffFDB45B, 0xffA4416B, 0),
  indigo('artIndigo', 0xff9389FF, 0xff3F3589, 0),
  noir('artNoir', 0xff65CBE7, 0xff524397, 1),
  forest('artForest', 0xff72F9BD, 0xff10435F, 1),
  cloud('artCloud', 0xffFFACD9, 0xff6383F9, 1),
  sunset('artSunset', 0xffFFB469, 0xffC44578, 1),
  arcade('artArcade', 0xff32F6ED, 0xff9936FF, 2),
  orbit('artOrbit', 0xffF79F65, 0xff7459F4, 2),
  warp('artWarp', 0xff61C2FF, 0xff6840DF, 2),
  cinema('artCinema', 0xffFFCC8A, 0xffD74778, 2),
  honey('artSceneHoney', 0xffffca55, 0xffb75a26, 0),
  fan('artSceneFan', 0xffefcc92, 0xff174c53, 0),
  pearl('artScenePearl', 0xffeaedff, 0xffa977be, 0),
  glass('artSceneGlass', 0xff28ebdb, 0xff414bca, 0),
  bamboo('artSceneBamboo', 0xffbbde72, 0xff17675e, 0),
  eclipse('artSceneEclipse', 0xfff19966, 0xff422575, 0),
  weave('artSceneWeave', 0xffe090a7, 0xff643760, 0),
  lotus('artSceneLotus', 0xffffbfd2, 0xff924697, 0),
  mesa('artSceneMesa', 0xffffad67, 0xff8e3453, 0),
  atlasLines('artSceneAtlasLines', 0xff8fd9ca, 0xff29518d, 0),
  keys('artSceneKeys', 0xffcfdbfd, 0xff494971, 0),
  mosaic('artSceneMosaic', 0xffffb588, 0xff478ba1, 0),
  lanterns('artSceneLanterns', 0xffffc35f, 0xffa93552, 1),
  rainpool('artSceneRainpool', 0xff70ddff, 0xff354185, 1),
  butterfly('artSceneButterfly', 0xfff2a4ff, 0xff5637a1, 1),
  snowfall('artSceneSnowfall', 0xffb4eaff, 0xff5768c3, 1),
  harbor('artSceneHarbor', 0xff77e5e9, 0xff2873c0, 1),
  reed('artSceneReed', 0xffffdb85, 0xff38796e, 1),
  bubbles('artSceneBubbles', 0xff71f8ff, 0xffe385ff, 1),
  moonphase('artSceneMoonphase', 0xffffe5a0, 0xff5743ab, 1),
  satin('artSceneSatin', 0xffff8d97, 0xffa53372, 1),
  dandelion('artSceneDandelion', 0xffffedb2, 0xff648cb9, 1),
  jellies('artSceneJellies', 0xff60fff8, 0xff9244ef, 2),
  firework('artSceneFirework', 0xffffb453, 0xfff943bb, 2),
  helix('artSceneHelix', 0xff3bd2ff, 0xffff6fa4, 2),
  spectrum('artSceneSpectrum', 0xff66f9a4, 0xff7943ff, 2),
  koi('artSceneKoi', 0xffff9550, 0xff146278, 2),
  vortex('artSceneVortex', 0xfffe6b85, 0xff564afb, 2),
  skyline('artSceneSkyline', 0xffff82cb, 0xff4342cd, 2),
  prism('artScenePrism', 0xff7bf6ff, 0xff755bff, 2),
  clockwork('artSceneClockwork', 0xffffc979, 0xff866351, 2),
  electric('artSceneElectric', 0xffde67ff, 0xff4d72ff, 2),
  comets('artSceneComets', 0xff82f4ff, 0xff4c47ba, 2),
  bloom('artSceneBloom', 0xffff77b7, 0xff743ee9, 2),
  waves('artSceneWaves', 0xff2cf8dc, 0xff2161db, 2),
  balloon('artSceneBalloon', 0xffffcd62, 0xffe84c73, 2),
  binary('artSceneBinary', 0xffffb563, 0xff598cff, 2),
  disco('artSceneDisco', 0xff56ffc7, 0xffff4cb7, 2);

  const BackdropArt(this.label, this.a, this.b, [this.intensity = 1]);
  final int intensity;
  final String label;
  final int a, b;
  bool get animated => intensity > 0;
}

/// Recheck clipping when the enclosing page changes size without scrolling.
class SceneViewport extends StatelessWidget {
  const SceneViewport({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) => _SceneBounds(bounds: box, child: child),
  );
}

class _SceneBounds extends InheritedWidget {
  const _SceneBounds({required this.bounds, required super.child});
  final BoxConstraints bounds;
  @override
  bool updateShouldNotify(_SceneBounds oldWidget) => bounds != oldWidget.bounds;
}

class SceneBackground extends StatefulWidget {
  const SceneBackground(
    this.art, {
    super.key,
    this.preview = false,
    this.vivid = false,
  });
  final BackdropArt art;
  final bool preview, vivid;
  @override
  State<SceneBackground> createState() => _SceneState();
}

class _SceneState extends State<SceneBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  ScrollPosition? _scroll;
  bool _visible = true, _scheduled = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => sync();
  void _check() {
    if (_scheduled || _scroll == null) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || _scroll == null) return;
      final box = context.findRenderObject();
      final viewport = _scroll!.context.notificationContext?.findRenderObject();
      _visible =
          box is RenderBox &&
          box.attached &&
          box.hasSize &&
          viewport is RenderBox &&
          viewport.attached &&
          viewport.hasSize &&
          (viewport.localToGlobal(Offset.zero) & viewport.size).overlaps(
            box.localToGlobal(Offset.zero) & box.size,
          );
      sync();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  late final clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.vivid) {
      context.dependOnInheritedWidgetOfExactType<_SceneBounds>();
    }
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_check);
      _scroll = scroll;
      _visible = scroll == null;
      _scroll?.addListener(_check);
    }
    _check();
    sync();
  }

  @override
  void didUpdateWidget(SceneBackground old) {
    super.didUpdateWidget(old);
    _check();
    sync();
  }

  void sync() {
    final state = WidgetsBinding.instance.lifecycleState;
    final play =
        _visible &&
        (state == null || state == AppLifecycleState.resumed) &&
        widget.art.animated &&
        !widget.preview &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final period = Duration(seconds: widget.art.intensity == 2 ? 9 : 18);
    if (play && (!clock.isAnimating || clock.duration != period)) {
      clock.duration = period;
      clock.repeat();
    }
    if (!play && clock.isAnimating) {
      clock.stop();
    }
  }

  @override
  void dispose() {
    _scroll?.removeListener(_check);
    WidgetsBinding.instance.removeObserver(this);
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _Scene(widget.art, clock, widget.preview || widget.vivid),
      ),
    ),
  );
}

class _Scene extends CustomPainter {
  _Scene(this.art, this.clock, this.preview) : super(repaint: clock);
  final BackdropArt art;
  final Animation<double> clock;
  final bool preview;
  @override
  bool shouldRepaint(_Scene old) => old.art != art || old.preview != preview;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final u = size.shortestSide / 100;
    canvas.scale(u);
    final w = size.width / u, h = size.height / u;
    final a = Color(art.a), b = Color(art.b);
    final p = art.index > BackdropArt.cinema.index
        ? (clock.value + .173) % 1.0 : clock.value;
    final t = p * math.pi * 2;
    Color tint(Color c, double k) =>
        c.withValues(alpha: k * (preview ? 1 : .32));
    final bg = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(w, h),
        [tint(a, .60), tint(b, .38), tint(b, .09)],
        const [0, .5, 1],
      );
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), bg);
    const white = Color(0xfffff8dd), ink = Color(0xff100f35);
    Paint fill(Color c, double alpha) => Paint()..color = tint(c, alpha);
    void line(
      double x,
      double y,
      double x2,
      double y2,
      Color c,
      double alpha, [
      double width = .5,
    ]) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x2, y2),
        fill(c, alpha)
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }

    void disc(double x, double y, double r, Color c, double opacity) {
      canvas.drawCircle(Offset(x, y), r, fill(c, opacity));
    }

    const tau = 2 * math.pi;
    double noise(int seed) => (math.sin(seed * 73.47 + 3.9) * 43758.55) % 1;
    void stroke(Path path, Color c, double alpha, double width) =>
        canvas.drawPath(path, fill(c, alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = width);
    void ray(double x, double y, double v, double r, Color c, double opacity, double width) =>
        line(x,y,x+r*math.cos(v),y+r*math.sin(v),c,opacity,width);
    void oval(double x,double y,double rx,double ry,Color c,double opacity) {
      canvas.drawOval(Rect.fromCenter(center:Offset(x,y),width:rx*2,height:ry*2),
          fill(c,opacity)..style=PaintingStyle.stroke..strokeWidth=.85);
    }
    void halo(double x,double y,double r,Color c,double opacity) {
      final center=Offset(x,y);
      canvas.drawCircle(center,r,Paint()..shader=ui.Gradient.radial(
        center,r,[tint(c,opacity),tint(c,0)]));
    }
    void tri(double x,double y,double x2,double y2,double x3,double y3,Color c,double opacity) {
      canvas.drawPath(Path()..moveTo(x,y)..lineTo(x2,y2)..lineTo(x3,y3)..close(),fill(c,opacity));
    }
    void shape(double x,double y,double r,int n,double angle,Color c,double opacity,{bool outline=false}) {
      final path=Path()..moveTo(x+r*math.cos(angle),y+r*math.sin(angle));
      for(var i=1;i<n;i++){
        final v=angle+tau*i/n;
        path.lineTo(x+r*math.cos(v),y+r*math.sin(v));
      }
      path.close();
      if(outline){stroke(path,c,opacity,1.7);}else{canvas.drawPath(path,fill(c,opacity));}
    }
    void leaf(double x,double y,double v,double length,Color c){
      canvas.save();
      canvas.translate(x,y);
      canvas.rotate(v);
      canvas.drawPath(Path()..moveTo(0,0)
        ..quadraticBezierTo(length*.54,-length*.34,length,0)
        ..quadraticBezierTo(length*.54,length*.34,0,0)..close(),fill(c,.84));
      canvas.restore();
    }
    void drift(int count,void Function(double,double,double,double) paintItem){
      for(var i=0;i<count;i++){
        final phase=noise(i+1)*tau, z=.52+.68*noise(i+2);
        final x=w*(.08+.84*noise(i+3))+7*math.sin(t*2+phase);
        final y=(h+80)*((noise(i+5)-p*(z>1?2:1))%1)-40;
        paintItem(x,y,z,phase);
      }
    }

    switch (art) {
      case BackdropArt.honey:
        for(var j=0;j<h/17+1;j++) {
          for(var i=0;i<w/20+1;i++) {
            shape(i*20.0+(j.isOdd?10:0),j*17.0,11,6,0,(i+j)%4==0?a:ink,.33);
          }
        }
      case BackdropArt.fan:
        for(var j=0;j<h/18+2;j++) {
          for(var i=0;i<w/36+1;i++) {
            final x=36.0*i+(j.isOdd?18:0),y=18.0*j;
            disc(x,y,18,ink,.68);
            for(var k=1;k<12;k++) {
              ray(x,y,k*math.pi/12,17,a,.65,.45);
            }
          }
        }
      case BackdropArt.pearl:
        for(var i=0;i<14;i++){
          final x=w*noise(i),y=h*noise(i+9),r=5+14*noise(i+3);
          disc(x,y,r,b,.48); halo(x-r*.28,y-r*.28,r*.76,white,.84);
          disc(x-r*.43,y-r*.45,r*.11,white,.95);
        }
      case BackdropArt.glass:
        for(var j=0;j<h/27+1;j++) {
          for(var i=0;i<w/27+1;i++){
            final x=i*27.0,y=j*27.0;
            tri(x,y,x+27,y,x,y+27,white,.28*noise(i+5*j));
            tri(x+27,y+27,x+27,y,x,y+27,ink,.48*noise(7*i+j));
          }
        }
      case BackdropArt.bamboo:
        for(var i=0;i<w/21+1;i++){
          final x=i*21.0;
          line(x,0,x+9,h,ink,.53,4);
          for(double y=13+i*7%25.0;y<h;y+=34){
            final v=x+y*9/h;
            line(v-3,y,v+3,y,a,.7,1);
            leaf(v,y,-.6,15,a); leaf(v,y,-2.5,10,ink);
          }
        }
      case BackdropArt.eclipse:
        halo(w*.5,h*.45,50,a,.95);
        disc(w*.5,h*.45,25,white,.95); disc(w*.5+1,h*.45-1,24.5,ink,1);
        for(var i=0;i<40;i++) {
          disc(noise(i)*w,noise(i+16)*h,.5,white,.48);
        }
      case BackdropArt.weave:
        for(double x=0;x<w+h;x+=27){
          line(x,0,x-h,h,ink,.36,11); line(w-x,0,w-x+h,h,a,.5,8);
          line(x+8,0,x+8-h,h,white,.58,.7);
        }
      case BackdropArt.lotus:
        for(var j=3;j>0;j--) {
          for(var i=0;i<12;i++) {
            leaf(w*.5,h*.5,i*tau/12+j*.26,15.0*j,j==2?b:a);
          }
        }
        disc(w*.5,h*.5,5,white,.9);
      case BackdropArt.mesa:
        disc(w*.52,h*.32,15,a,.94);
        for(var i=0;i<7;i++){
          final x=w*i/6,y=h*(.34+noise(i)*.45);
          line(x,h,x,y,i.isEven?ink:b,.83,w*.19);
          line(x-w*.06,h,x-w*.06,y,a,.35,2);
        }
      case BackdropArt.atlasLines:
        for(double y=-24;y<h+24;y+=5){
          final path=Path()..moveTo(0,y)..cubicTo(w*.4,y+65*math.sin(y*.04),w*.6,y-72,w,y+4);
          stroke(path,a,.55,.72);
        }
      case BackdropArt.keys:
        canvas.translate(w*.5,h*.5); canvas.rotate(-.53);
        for(var i=-16;i<=16;i++){
          final x=11.0*i;
          canvas.drawRect(Rect.fromLTWH(x,-h,10,h*2),fill(white,.42));
          if(i%7!=2&&i%7!=6)canvas.drawRect(Rect.fromLTWH(x+7,-h,6,h+12),fill(ink,.98));
        }
      case BackdropArt.mosaic:
        for(var i=0;i<85;i++) {
          shape(w*noise(i),h*noise(i+20),2+noise(i+5)*5,3+i%4,i*.8,[a,b,white,ink][i%4],.64);
        }
      case BackdropArt.lanterns:
        drift(13,(x,y,z,q){
          halo(x,y,15*z,a,.7);
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center:Offset(x,y),width:9*z,height:12*z),Radius.circular(3*z)),fill(a,.79));
          line(x-3*z,y+6*z,x+3*z,y+6*z,ink,.8,1);
          disc(x,y+3*z,z*1.6,white,.95);
        });
      case BackdropArt.rainpool:
        for(var i=0;i<18;i++){
          final f=(p*3+noise(i))%1;
          oval(w*noise(i+4),h*noise(i+7),18*f,7*f,a,.85*(1-f));
        }
      case BackdropArt.butterfly:
        drift(10,(x,y,z,q){
          final r=z*(4+3*math.sin(9*t+q));
          for(final side in [-1,1]){
            leaf(x,y,side*.95-1.57,r*1.6,a);
            leaf(x,y,side*1.14+1.57,r,b);
          }
          line(x,y-3*z,x,y+3*z,white,.9,1);
        });
      case BackdropArt.snowfall:
        drift(22,(x,y,z,q){
          for(var k=0;k<6;k++) {
            ray(x,h-y,k*tau/6+t+q,z*5,white,.8,.68);
          }
          disc(x,h-y,z,a,.9);
        });
      case BackdropArt.harbor:
        for(var i=0;i<6;i++){
          final x=(w+40)*((p+i*.37)%1)-20,y=h*(.25+i*.12)+2*math.sin(t*4+i);
          tri(x,y,x,y-15,x-9,y,white,.88);
          tri(x+1,y,x+1,y-11,x+7,y,a,.75);
          line(x-8,y+2,x+7,y+2,ink,.86,2);
          line(x-17,y+5,x+4,y+5,white,.47,.8);
        }
      case BackdropArt.reed:
        for(var i=0;i<36;i++){
          final x=noise(i)*w,y=h*(.29+noise(i+1)*.66),v=x+9*math.sin(t+x*.05);
          stroke(Path()..moveTo(x,h)..quadraticBezierTo(x,y,v,y),ink,.68,.8);
          leaf(v,y,-1.45+.45*math.sin(t+x*.05),10,a);
        }
      case BackdropArt.bubbles:
        drift(15,(x,y,z,q){
          final r=z*11;
          oval(x,y,r,r,white,.68);
          disc(x-r*.4,y-r*.6,r*.16,white,.9);
          disc(x+r*.16,y+r*.48,r*.36,b,.29);
        });
      case BackdropArt.moonphase:
        for(var i=0;i<9;i++){
          final f=t+i*tau/9,x=w*(.2+.3*(i%3)),y=h*(.2+.3*(i~/3));
          disc(x,y,10,a,.94);disc(x+8*math.sin(f),y-2,10,ink,.94);
        }
      case BackdropArt.satin:
        for(var i=0;i<10;i++){
          final x=w*i/9;
          stroke(Path()..moveTo(x,0)..cubicTo(x+60*math.sin(t+i*.3),h*.3,x-62,h*.8,x,h),i.isEven?a:b,.5,7);
        }
      case BackdropArt.dandelion:
        drift(17,(x,y,z,q){
          final angle=t+q;
          ray(x,y,angle,z*11,white,.9,.55);
          for(var i=-3;i<=3;i++) {
            ray(x,y,angle+math.pi+i*.37,z*5,white,.65,.45);
          }
        });
      case BackdropArt.jellies:
        drift(6,(x,y,z,q){
          final r=z*(10+2*math.cos(4*t+q));
          halo(x,y,23*z,a,.65);
          for(var k=-2;k<=2;k++){
            final v=x+k*3*z,d=5*math.sin(5*t+k+q);
            stroke(Path()..moveTo(v,y)..cubicTo(v+d,y+9*z,v-d,y+17*z,v+d,y+26*z),a,.82,.68);
          }
          canvas.drawArc(Rect.fromCircle(center:Offset(x,y),radius:r),math.pi,math.pi,true,fill(a,.83));
          disc(x-r*.36,y-r*.55,r*.15,white,.78);
        });
      case BackdropArt.firework:
        for(var i=0;i<5;i++){
          final f=(p*3+i*.21)%1,x=w*(.12+noise(i)*.76),y=h*(.2+.49*noise(i+4))+22*f*f;
          final c=i.isEven?a:b;
          halo(x,y,28*f+.1,c,.55*(1-f));
          for(var k=0;k<22;k++){
            final v=k*tau/22,r=math.sqrt(f)*(k.isEven?33.0:22.0);
            final dx=x+r*math.cos(v),dy=y+r*math.sin(v);
            ray(dx,dy,v+math.pi,6*f,c,1-f,1.4);
            disc(dx,dy,1.2*(1-f),white,1-f);
          }
        }
      case BackdropArt.helix:
        for(var i=0;i<32;i++){
          final y=h*i/31,v=3*t+i*.34,r=w*.32*math.sin(v);
          line(w*.5-r,y,w*.5+r,y,white,.38,.72);
          for(final side in [-1,1]){
            final x=w*.5+side*r,z=2.2+side*math.cos(v),c=side==1?a:b;
            halo(x,y,z*3,c,.64);disc(x,y,z,c,.9);
          }
        }
      case BackdropArt.spectrum:
        for(var i=0;i<24;i++){
          final x=w*(i+.5)/24,r=h*(.18+.1*math.sin(7*t+i)+.07*math.sin(4*t+i*.3));
          final c=Color.lerp(a,b,i/23)!;
          line(x,h*.58-r,x,h*.58,c,.88,w/32);
          line(x,h*.61,x,h*.61+r*.63,c,.34,w/32);
          disc(x,h*.58-r-5,1.1,white,.83);
        }
      case BackdropArt.koi:
        for(var i=0;i<7;i++){
          final v=t+i*tau/7,r=27+8*math.sin(i*3.0);
          canvas.save();canvas.translate(w*.5+r*math.cos(v),h*.5+r*math.sin(v));canvas.rotate(v+.18*math.sin(8*t+i));
          final tail=4*math.sin(9*t+i);
          tri(0,6,tail-5,15,tail+5,15,a,.87);
          leaf(0,10,-math.pi/2,21,i.isEven?white:a);
          disc(0,-3,2.4,i.isEven?a:white,.95);disc(1,-7,.74,ink,1);
          canvas.restore();
        }
      case BackdropArt.vortex:
        for(var i=0;i<19;i++){
          final f=(p*2+i/19)%1;
          shape(w*.5,h*.5,1+f*f*size.longestSide/u,4,t+f*3,i.isEven?a:b,.85,outline:true);
          disc(w*.5+33*f*math.cos(t*3+i),h*.5+33*f*math.sin(t*3+i),2*f,white,.82);
        }
      case BackdropArt.skyline:
        disc(w*.7,h*.23,14,white,.83);
        for(var j=1;j<=2;j++) {
          for(var i=0;i<12;i++){
            final x=w*((i/12-p*j)%1),y=h*(.31+.25*noise(i)+.17*(j-1));
            for(final v in [x,x-w]){
              canvas.drawRect(Rect.fromLTWH(v,y,w/12+1,h-y),fill(j==1?b:ink,.95));
              for(var k=0;k<5;k++) {
                line(v+2,y+4+k*6,v+w/16,y+4+k*6,a,.54+.4*math.cos(5*t+i*k),1.6);
              }
            }
          }
        }
      case BackdropArt.prism:
        final y=h*.5+5*math.sin(2*t);
        shape(w*.5,y,25,3,-math.pi/2,white,.35);
        line(0,h*.5,w*.5,y,white,.95,2);
        for(var k=0;k<7;k++){
          final v=y+(k-3)*(8+4*math.sin(t));
          final c=Color([0xffff5757,0xffff983e,0xffffed54,0xff51ee90,0xff5feaff,0xff666bff,0xffdf7aff][k]);
          line(w*.5,y,w,v,c,.91,2.6);
          final f=(3*p+k/7)%1;
          disc(w*(.5+.5*f),y+(v-y)*f,1.4,white,.89);
        }
      case BackdropArt.clockwork:
        for(var i=0;i<3;i++){
          final x=w*[.3,.67,.39][i],y=h*[.3,.53,.78][i],v=i.isOdd?-t:t;
          oval(x,y,18,18,a,.9);
          for(var k=0;k<16;k++) {
            ray(x,y,v+k*tau/16,21,a,.64,k.isEven?2.0:.7);
          }
          disc(x,y,14,ink,.96);ray(x,y,6*v,12,white,.95,1);ray(x,y,v,8,a,.95,2);disc(x,y,2,a,.88);
        }
      case BackdropArt.electric:
        final x=w*.5,y=h*.5;
        oval(x,y,44,44,a,.73);halo(x,y,43,b,.85);
        for(var k=0;k<9;k++){
          final v=t+k*tau/9,d=8*math.sin(t*5+k);
          final end=Offset(x+43*math.cos(v),y+43*math.sin(v));
          final path=Path()..moveTo(x,y)..quadraticBezierTo(x+21*math.cos(v)+d,y+21*math.sin(v)-d,end.dx,end.dy);
          stroke(path,a,.36,4);stroke(path,white,.88,.67);
          halo(end.dx,end.dy,6,a,.98);
        }
        disc(x,y,6,a,.92);
      case BackdropArt.comets:
        for(var i=0;i<42;i++){
          final f=(p*(2+i%3)+noise(i))%1,x=(w+65)*noise(i+4)-65*f,y=(h+55)*f-5;
          final z=1+noise(i+10);
          line(x,y,x+8*z,y-15*z,b,.65,z);
          line(x,y,x+4*z,y-7*z,a,.92,.75*z);
          halo(x,y,4*z,a,.7);disc(x,y,z*.81,white,.9);
        }
      case BackdropArt.bloom:
        for(var j=3;j>=1;j--) {
          for(var i=0;i<14;i++){
            final v=tau*i/14+(j.isEven?t:-t),r=j*(11+3*math.sin(t*4+j));
            leaf(w*.5,h*.5,v,r,j.isEven?b:a);
            disc(w*.5+r*math.cos(v),h*.5+r*math.sin(v),1.4,white,.84);
          }
        }
        halo(w*.5,h*.5,14,white,.96);
      case BackdropArt.waves:
        for(var j=0;j<20;j++){
          final path=Path();
          for(var i=0;i<=42;i++){
            final x=w*i/42,y=h*(.24+j*.028)+14*math.sin(t*2+i*.19+j*.35)+7*math.sin(t*3-i*.28);
            if(i==0){path.moveTo(x,y);}else{path.lineTo(x,y);}
            if(i==(p*42+j*3).floor()%42)disc(x,y,1.6,white,.85);
          }
          stroke(path,Color.lerp(a,b,j/19)!,.82,1);
        }
      case BackdropArt.balloon:
        drift(8,(x,y,z,q){
          final r=z*10;
          line(x-r*.6,y,x,y+r*1.6,white,.7,.5);line(x+r*.6,y,x,y+r*1.6,white,.7,.5);
          disc(x,y,r,b,.98);
          for(final s in [.7,.35]) {
            canvas.drawOval(Rect.fromCenter(center:Offset(x,y),width:2*r*s,height:2*r),fill(s>.4?a:white,.87));
          }
          line(x-r*.18,y+r*1.6,x+r*.18,y+r*1.6,ink,.96,r*.32);
          halo(x,y+r,4*z,white,.55+.4*math.sin(q+8*t));
        });
      case BackdropArt.binary:
        for(var j=0;j<2;j++){
          final v=2*t+j*math.pi,x=w*.5+28*math.cos(v),y=h*.5+17*math.sin(v),c=j==0?a:b;
          for(var k=1;k<24;k++){
            final r=8+k*1.5,d=v-k*.25;
            disc(x+r*math.cos(d),y+r*math.sin(d),2-k*.07,c,.8);
          }
          halo(x,y,27,c,.97);disc(x,y,6,c,.97);disc(x,y,3,white,.94);
        }
      case BackdropArt.disco:
        for(var i=0;i<8;i++){
          final x=w*(.5+.48*math.sin(t*2+i));
          tri(w*i/7,0,x-14,h,x+14,h,i.isEven?a:b,.23);
        }
        for(var j=0;j<6;j++) {
          for(var i=0;i<10;i++){
            final y=h*(.56+.075*j),x=w*(i+.5)/10;
            line(x-w*.04,y,x+w*.04,y,i.isEven?a:b,.55+.42*math.sin(5*t+i+j),h*.053);
          }
        }
      case BackdropArt.linen:
        for (double x = 0; x < w + h; x += 5) {
          line(x, 0, x - h, h, white, .16, .3);
          line(w - x, 0, w - x + h, h, ink, .12, .3);
        }
      case BackdropArt.jade:
      case BackdropArt.indigo:
        final rings = art == BackdropArt.jade;
        for (var i = 1; i <= 12; i++) {
          final brush = fill(i.isEven ? a : b, .24)
            ..style = PaintingStyle.stroke
            ..strokeWidth = rings ? 2 : .6;
          final radius = i * size.longestSide / u / 10;
          final center = Offset(w * .87, h * .74);
          if (rings) {
            canvas.drawCircle(center, radius, brush);
          } else {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(
                  center: Offset(w * .5, h * .5),
                  width: radius * 1.6,
                  height: radius * 1.6,
                ),
                const Radius.circular(12),
              ),
              brush,
            );
          }
        }
      case BackdropArt.dune:
      case BackdropArt.sunset:
        final sky = art == BackdropArt.sunset;
        disc(w * .68, h * .32 + 3 * math.sin(t), 15, white, .76);
        for (var i = 0; i < 5; i++) {
          final y = h * (.48 + i * .11);
          canvas.drawPath(
            Path()
              ..moveTo(0, y)
              ..cubicTo(
                w * .44,
                y + (i.isEven ? -28 : 23),
                w * .7,
                y + (i.isEven ? 21 : -20),
                w,
                y - 7,
              )
              ..lineTo(w, h)
              ..lineTo(0, h)
              ..close(),
            fill(i.isEven ? b : a, .46),
          );
        }
        if (sky) {
          for (var i = 0; i < 5; i++) {
            final x = w * ((p + i * .07) % 1.2) - 12,
                y = h * .21 + 7 * math.sin(t + i);
            final wing = 2 * math.cos(6 * t + i);
            line(x - 3, y - wing, x, y, ink, .7, .9);
            line(x, y, x + 3, y - wing, ink, .7, .9);
          }
          for (final x in [w * .12, w * .90]) {
            line(x, h * .24, x, h, ink, .8, 2);
            line(x - 6, h * .29, x + 6, h * .29, ink, .8, 1);
          }
          canvas.drawPath(
            Path()
              ..moveTo(w * .12, h * .29)
              ..quadraticBezierTo(w * .52, h * .56, w * .9, h * .29),
            fill(ink, .7)
              ..style = PaintingStyle.stroke
              ..strokeWidth = .5,
          );
        }
      case BackdropArt.cloud:
        disc(w * .63, h * .29, 14, white, .78);
        for (var i = 0; i < 10; i++) {
          final x = ((i * .37 + p * (1 + i % 2)) % 1) * (w + 68) - 34,
              y = h * (.19 + i * .09);
          for (var j = -2; j <= 2; j++) {
            disc(x + j * 9, y + 3 * j.abs(), 12 - j.abs() * 2, white, .56);
          }
        }
      case BackdropArt.forest:
        for (var i = 0; i < 23; i++) {
          final x = (i * 37 % 100) * w / 100,
              y = (.26 + (i * 19 % 45) / 100) * h;
          for (var j = 0; j < 3; j++) {
            final top = y + j * h * .14;
            canvas.drawPath(
              Path()
                ..moveTo(x, top)
                ..lineTo(x + 13, top + h * .35)
                ..lineTo(x - 13, top + h * .35)
                ..close(),
              fill(i.isEven ? ink : b, .46),
            );
          }
        }
        for (var i = 0; i < 28; i++) {
          final x = (i * 17 % 100) * w / 100 + 5 * math.sin(t + i),
              y = (i * 37 % 100) * h / 100 + 7 * math.sin(t * 2 + i);
          disc(x, y, 2.1, a, .18);
          disc(x, y, .75, white, .6 + .36 * math.sin(t * 5 + i));
        }
      case BackdropArt.noir:
      case BackdropArt.cinema:
        if (art == BackdropArt.cinema) {
          for (var i = 0; i < 4; i++) {
            final x = w * (.12 + i * .25),
                target = x + .36 * w * math.sin(t * 2 + i);
            canvas.drawPath(
              Path()
                ..moveTo(x, h * .8)
                ..lineTo(target - 16, 0)
                ..lineTo(target + 16, 0)
                ..close(),
              fill(white, .36),
            );
          }
        } else {
          disc(w * .26, h * .25, 12, white, .75);
          for (var i = 0; i < 58; i++) {
            final x = (i * 41.0) % w,
                y = ((i * .37 + p * 4) % 1) * (h + 12) - 6;
            line(x, y, x - 2, y + 5, a, .58, .45);
          }
        }
        for (var i = 0; i < 16; i++) {
          final x = i * w / 16, y = h * (.43 + .32 * math.sin(i * 37).abs());
          canvas.drawRect(
            Rect.fromLTWH(x, y, w / 16 + .1, h - y),
            fill(ink, .78),
          );
          for (var j = 0; j < 5; j++) {
            line(
              x + 1.5,
              y + 3 + 5 * j,
              x + w / 16 - 1.5,
              y + 3 + 5 * j,
              a,
              .48 + .4 * math.cos(3 * t + i * j),
              1,
            );
          }
        }
      case BackdropArt.arcade:
        disc(w * .5, h * .38, 22, b, .98);
        for (var i = 0; i < 6; i++) {
          line(
            w * .5 - 21,
            h * .38 + i * 3,
            w * .5 + 21,
            h * .38 + i * 3,
            a,
            .65,
            1.3,
          );
        }
        canvas.drawRect(Rect.fromLTWH(0, h * .56, w, h * .44), fill(ink, .84));
        for (var i = -10; i <= 10; i++) {
          line(w * .5 + i * w * .05, h * .56, w * .5 + i * w * .28, h, a, .5);
        }
        for (var i = 0; i < 12; i++) {
          final f = (i + (p * 5) % 1) / 12;
          final y = h * (.56 + .44 * f * f);
          line(0, y, w, y, a, math.sin(math.pi * f) * .9);
        }
      case BackdropArt.orbit:
      case BackdropArt.warp:
        final orbit = art == BackdropArt.orbit;
        for (var i = 0; i < 90; i++) {
          final angle = i * 2.4;
          final f = (i * .217 + p * (1 + i % 3)) % 1;
          final r = orbit ? (i * .217) % 1 : f * f;
          final dx = w * .74 * math.cos(angle), dy = h * .74 * math.sin(angle);
          final x = w * .5 + r * dx, y = h * .5 + r * dy;
          if (orbit) {
            disc(x, y, .6, white, .6 + .35 * math.cos(t * 2 + i));
          } else {
            line(
              x,
              y,
              x + dx * r * .24,
              y + dy * r * .24,
              i.isEven ? white : a,
              math.sin(math.pi * f) * .9,
              .45 + f,
            );
          }
        }
        if (orbit) {
          canvas.save();
          canvas.translate(w * .5, h * .5 + 4 * math.sin(t));
          canvas.rotate(-.34);
          final ring = Rect.fromCenter(
            center: Offset.zero,
            width: 84,
            height: 21,
          );
          final brush = fill(white, .86)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8;
          canvas.drawArc(ring, math.pi, math.pi, false, brush);
          canvas.drawCircle(
            Offset.zero,
            22,
            Paint()
              ..shader = ui.Gradient.linear(
                const Offset(-12, -16),
                const Offset(8, 21),
                [tint(a, 1), tint(b, 1)],
              ),
          );
          canvas.drawArc(ring, 0, math.pi, false, brush);
          disc(42 * math.cos(t * 2), 10.5 * math.sin(t * 2), 3, white, .96);
          canvas.restore();
        }

      case BackdropArt.aurora:
      case BackdropArt.pulse:
        for (var i = 0; i < 4; i++) {
          final y = h * (.18 + i * .105);
          final path = Path()
            ..moveTo(-5, y)
            ..cubicTo(
              w * .25,
              y + 30 * math.sin(t + i),
              w * .68,
              y - 38 * math.cos(t + i),
              w + 5,
              y - 7,
            )
            ..lineTo(w + 5, y + 55)
            ..lineTo(-5, y + 55)
            ..close();
          final c = i.isEven ? a : b;
          canvas.drawPath(
            path,
            Paint()
              ..shader = ui.Gradient.linear(
                Offset(0, y - 16),
                Offset(0, y + 35),
                [tint(c, .73), tint(c, 0)],
              ),
          );
        }
      case BackdropArt.peaks:
      case BackdropArt.sakura:
        canvas.drawCircle(
          Offset(.73 * w, h * .27 + 3 * math.sin(t)),
          17,
          Paint()..color = tint(const Color(0xffffebbd), .9),
        );
        for (var i = 0; i < 3; i++) {
          final y = h * (.45 + .16 * i);
          final ridge = Path()..moveTo(0, h);
          for (var j = 0; j <= 12; j++) {
            ridge.lineTo(w * j / 12, y + 14 * math.sin(j * 1.07 + i * 4));
          }
          canvas.drawPath(
            ridge
              ..lineTo(w, h)
              ..close(),
            Paint()..color = tint(b, .34 + i * .19),
          );
        }
        for (var i = 0; i < 27; i++) {
          final petal = art == BackdropArt.sakura;
          final x = (i * 37.0 + 5 * math.sin(t + i)) % w,
              y = (i * 53.0 + (petal ? clock.value * h : 0)) % h;
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(x, y),
              width: petal ? 3 : .8,
              height: petal ? 1.6 : .8,
            ),
            Paint()
              ..color = tint(
                petal ? a : const Color(0xffffffff),
                .75 + .22 * math.sin(t + i),
              ),
          );
        }
      case BackdropArt.love:
      case BackdropArt.candy:
        for (var i = 0; i < 24; i++) {
          canvas.save();
          canvas.translate((i * 37.0) % w, (i * 49.0 - clock.value * h) % h);
          canvas.rotate(.45 * math.sin(i + t));
          canvas.scale(.4 + (i % 4) * .26);
          final paint = Paint()..color = tint(i.isEven ? a : b, .58);
          if (art == BackdropArt.love) {
            canvas.drawPath(
              Path()
                ..moveTo(0, 5)
                ..cubicTo(-12, -3, -4, -8, 0, -3)
                ..cubicTo(4, -8, 12, -3, 0, 5),
              paint,
            );
          } else {
            canvas.drawRRect(
              RRect.fromLTRBR(-6, -2, 6, 2, const Radius.circular(2)),
              paint,
            );
          }
          canvas.restore();
        }
      case BackdropArt.lagoon:
      case BackdropArt.berry:
        for (final (x, y, c) in [(.15, .16, b), (.9, .52, a), (.3, .9, b)]) {
          final center = Offset(x * w, y * h);
          canvas.drawCircle(
            center,
            78,
            Paint()
              ..shader = ui.Gradient.radial(center, 78, [
                tint(c, .95),
                tint(c, 0),
              ]),
          );
        }
      case BackdropArt.carbon:
      case BackdropArt.slate:
        for (double x = -h; x < w; x += art == BackdropArt.carbon ? 5 : 28) {
          canvas.drawLine(
            Offset(x, 0),
            Offset(x + h, h),
            Paint()
              ..strokeWidth = (art == BackdropArt.carbon ? .35 : 12.0)
              ..color = tint(a, .23),
          );
        }
    }
    canvas.restore();
  }
}
