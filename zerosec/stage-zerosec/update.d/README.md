# One-time update steps

`zerosec self-update` copies changed files (see `../update.manifest`) and
installs packages added to the package lists. A change that needs more than
that, such as enabling a new service, editing `config.txt` or removing an old
file, goes here as a numbered script:

    update.d/001-enable-something.sh

Each script runs once on each Pi, as root, from the downloaded
`stage-zerosec/` directory, in name order. A Pi records the steps it has run
in `/etc/zerosec/update-steps.done`; images built after a step was added
count it as done, because the stage scripts already do the same thing.
A step that fails is retried at the next self-update, so write steps that can
safely run twice.
