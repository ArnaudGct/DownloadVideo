"""Jeu local reproductible. python3 tests/demo.py [--port 48764]"""
import argparse
import functools
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import tempfile
import subprocess
import time

class Handler(SimpleHTTPRequestHandler):
    def simulated_status(self):
        for path, code in [('/quota.mp4',429),('/prive.mp4',403)]:
            if self.path.split('?')[0]==path:
                self.send_error(code)
                return True
        return False

    def do_HEAD(self):
        if not self.simulated_status():
            super().do_HEAD()

    def do_GET(self):
        if self.simulated_status():
            return
        if self.path.startswith('/retard.mp4'):
            time.sleep(2)
            self.path='/Mire.mp4'
        if self.path.startswith('/lent.mp4'):
            self.path='/Mire.mp4'
            self.slow=True
        super().do_GET()

    def copyfile(self, source, output):
        if not getattr(self,'slow', False):
            return super().copyfile(source, output)
        try:
            while chunk := source.read(2048):
                output.write(chunk)
                output.flush()
                time.sleep(.2)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, fmt, *args):
        pass

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port',type=int,default=48764)
    parser.add_argument('--etendu',action='store_true',help='Ajouter un plan long pour annuler pendant FFmpeg')
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='downloadvideo-demo-') as tmp:
        folder=Path(tmp)
        ffmpeg='/opt/homebrew/bin/ffmpeg'
        subprocess.run([ffmpeg,'-v','error','-f','lavfi','-i','testsrc2=size=480x270:rate=25','-f','lavfi','-i','sine=frequency=440:sample_rate=48000','-t','4','-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-movflags','+faststart',str(folder/'Mire.mp4')],check=True)
        subprocess.run([ffmpeg,'-v','error','-i',str(folder/'Mire.mp4'),'-map','0:v','-map','0:a','-c','copy','-f','dash',str(folder/'Plans.mpd')],check=True)
        subprocess.run([ffmpeg,'-v','error','-i',str(folder/'Mire.mp4'),'-an','-c:v','copy',str(folder/'muet.mp4')],check=True)
        subprocess.run([ffmpeg,'-v','error','-i',str(folder/'Mire.mp4'),'-map','0:v','-c','copy','-init_seg_name','seul-init.m4s','-media_seg_name','seul-$Number$.m4s','-f','dash',str(folder/'video-seule.mpd')],check=True)
        if args.etendu:
            subprocess.run([ffmpeg,'-v','error','-f','lavfi','-i','smptebars=size=1280x720:rate=30','-f','lavfi','-i','sine=frequency=330','-t','80','-c:v','mpeg4','-q:v','10','-c:a','aac','-movflags','+faststart',str(folder/'Long.mp4')],check=True)
        server=ThreadingHTTPServer(('127.0.0.1',args.port),functools.partial(Handler,directory=tmp))
        print(f'Mire : http://127.0.0.1:{args.port}/Mire.mp4',flush=True)
        server.serve_forever()
if __name__=='__main__':
    main()
