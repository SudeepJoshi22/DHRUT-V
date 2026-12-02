import os
import re
import shutil
import subprocess
import shlex
import logging
import random
import string
from string import Template
import sys

import riscof.utils as utils
import riscof.constants as constants
from riscof.pluginTemplate import pluginTemplate

logger = logging.getLogger()

class spike(pluginTemplate):
    __model__ = "spike"
    __version__ = "0.1"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)

        config = kwargs.get('config')
        if config is None:
            print("Please enter input file paths in configuration.")
            raise SystemExit(1)
        self.dut_exe = os.path.join(config['PATH'] if 'PATH' in config else "","spike")
        self.num_jobs = str(config['jobs'] if 'jobs' in config else 1)
        self.timeout = int(config.get('timeout', 30))
        if self.timeout <= 0:
            raise ValueError('Spike timeout must be positive')
        self.pluginpath=os.path.abspath(config['pluginpath'])
        self.isa_spec = os.path.abspath(config['ispec'])
        self.platform_spec = os.path.abspath(config['pspec'])
        if 'target_run' in config and config['target_run']=='0':
            self.target_run = False
        else:
            self.target_run = True

    def initialise(self, suite, work_dir, archtest_env):
       self.work_dir = work_dir
       self.suite_dir = suite
       self.compile_cmd = 'riscv-none-elf-gcc -march={0} -mno-relax \
         -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles -g\
         -T '+self.pluginpath+'/env/link.ld\
         -I '+self.pluginpath+'/env/\
         -I ' + archtest_env + ' {1} -o {2} {3}'

    def build(self, isa_yaml, platform_yaml):
      ispec = utils.load_yaml(isa_yaml)['hart0']
      self.xlen = ('64' if 64 in ispec['supported_xlen'] else '32')
      self.isa = ispec['ISA'].lower()
      self.isa = re.sub(r'(?<!_)zicsr', '_zicsr', self.isa)
      self.compile_cmd = self.compile_cmd+' -mabi='+('lp64 ' if 64 in ispec['supported_xlen'] else 'ilp32 ')

    def runTests(self, testList):
      # Create make utility object
      mk = os.path.join(self.work_dir, "Makefile." + self.name[:-1])
      if os.path.exists(mk):
          os.remove(mk)
      self.make = utils.makeUtil(makefilePath=mk)
      self.make.makeCommand = "make -j" + self.num_jobs

      for testname in testList:
          testentry = testList[testname]
          test = testentry['test_path']
          test_dir = testentry['work_dir']

          elf = 'spike.elf'
          sig_file = os.path.join(test_dir, self.name[:-1] + ".signature")
          if os.path.exists(sig_file):
              os.remove(sig_file)

          compile_macros = ' '.join(shlex.quote('-D' + macro) for macro in testentry['macros'])
          cmd = self.compile_cmd.format(testentry['isa'].lower(), shlex.quote(test), elf, compile_macros)
          if self.target_run:
            simcmd = (
                f'timeout {self.timeout} {shlex.quote(self.dut_exe)} -l --log-commits '
                f'--isa={shlex.quote(self.isa)} --priv=m '
                f'+signature={shlex.quote(sig_file)} +signature-granularity=4 {elf} '
                f'2> spike.log && test -s {shlex.quote(sig_file)}'
            )
          else:
            simcmd = 'echo "NO RUN"'

          # concatenate all commands that need to be executed within a make-target.
          execute = '@set -eu; cd {0}; {1}; {2}'.format(shlex.quote(test_dir), cmd, simcmd)

          # create a target in the file.
          self.make.add_target(execute)

      # execute all the targets in the makefile.
      result = self.make.execute_all(self.work_dir, timeout=max(300, len(testList) * (self.timeout + 30)))
      if result != 0:
          raise RuntimeError(f'Spike build/run failed with status {result}')

      # if target runs are not required then we simply exit as this point after running all
      # the makefile targets.
      if not self.target_run:
          raise SystemExit
