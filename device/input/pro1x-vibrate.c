/* pro1x-vibrate ON[@PCT] [OFF ON[@PCT]]... — vibrate the phone's motor directly
 *
 * Plays a pattern of buzzes, in milliseconds: "pro1x-vibrate 80" buzzes
 * once, "pro1x-vibrate 60 120 60" twice.  A buzz may carry a strength in
 * percent of the full one: "pro1x-vibrate 400@40" buzzes softly (the
 * aw86224 driver scales its drive level by the effect's magnitude).  A
 * pause of 0 joins two buzzes, for a ramp: "80@30 0 80@60 0 80@100".  It
 * finds the force-feedback
 * input device that can rumble (aw86224-haptics on the Pro1X) by its
 * capabilities, uploads a full-strength FF_RUMBLE effect and plays it,
 * with no daemon in between: the charge-limit service uses it, as root,
 * under Sway and Phosh alike.  The motor's strength is the driver's
 * (config.scm's vibration-level).  Exits 1 when no such device exists.
 */
#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define BITS_PER_LONG (sizeof(long) * 8)
#define TEST_BIT(bit, array) \
	((array[(bit) / BITS_PER_LONG] >> ((bit) % BITS_PER_LONG)) & 1)

static int open_motor(void)
{
	DIR *dir = opendir("/dev/input");
	struct dirent *ent;
	int fd = -1;

	if (!dir)
		return -1;
	while (fd < 0 && (ent = readdir(dir))) {
		unsigned long ff[(FF_MAX + BITS_PER_LONG) / BITS_PER_LONG] = { 0 };
		char path[300];

		if (strncmp(ent->d_name, "event", 5))
			continue;
		snprintf(path, sizeof path, "/dev/input/%s", ent->d_name);
		fd = open(path, O_RDWR | O_CLOEXEC);
		if (fd < 0)
			continue;
		if (ioctl(fd, EVIOCGBIT(EV_FF, sizeof ff), ff) < 0 ||
		    !TEST_BIT(FF_RUMBLE, ff)) {
			close(fd);
			fd = -1;
		}
	}
	closedir(dir);
	return fd;
}

static void sleep_ms(long ms)
{
	struct timespec t = { ms / 1000, (ms % 1000) * 1000000L };

	nanosleep(&t, NULL);
}

static void send(int fd, int type, int code, int value)
{
	struct input_event ev = { .type = type, .code = code, .value = value };

	if (write(fd, &ev, sizeof ev) < 0)
		perror("pro1x-vibrate: write");
}

int main(int argc, char **argv)
{
	struct ff_effect effect = {
		.type = FF_RUMBLE,
		.id = -1,
		.u.rumble = { .strong_magnitude = 0xffff, .weak_magnitude = 0xffff },
	};
	int fd, i;

	if (argc < 2) {
		fprintf(stderr, "usage: pro1x-vibrate ON[@PCT] [OFF ON[@PCT]]... (ms, %% of full strength)\n");
		return 2;
	}
	fd = open_motor();
	if (fd < 0) {
		fprintf(stderr, "pro1x-vibrate: no rumble device\n");
		return 1;
	}
	/* Full strength: another user of the motor may have lowered it. */
	send(fd, EV_FF, FF_GAIN, 0xffff);
	for (i = 1; i < argc; i++) {
		char *end;
		long ms = strtol(argv[i], &end, 10);
		long pct = 100;

		if (*end == '@')
			pct = strtol(end + 1, NULL, 10);
		if (pct < 1)
			pct = 1;
		if (pct > 100)
			pct = 100;
		if (ms <= 0 || ms > 2000)
			continue;
		if (i % 2 == 0) {	/* a pause */
			sleep_ms(ms);
			continue;
		}
		effect.replay.length = ms;
		effect.u.rumble.strong_magnitude = 0xffff * pct / 100;
		effect.u.rumble.weak_magnitude = 0xffff * pct / 100;
		if (ioctl(fd, EVIOCSFF, &effect) < 0) {
			perror("pro1x-vibrate: EVIOCSFF");
			return 1;
		}
		send(fd, EV_FF, effect.id, 1);
		sleep_ms(ms);
	}
	/* The effect ends with the file: let the last buzz finish first. */
	sleep_ms(20);
	close(fd);
	return 0;
}
