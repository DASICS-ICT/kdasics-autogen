/* Static RV64 guest verifier for dummy_get_drvinfo (ETHTOOL_GDRVINFO) and
 * dummy_change_carrier (RTM_SETLINK / IFLA_CARRIER). */
#include <errno.h>
#include <linux/ethtool.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <linux/sockios.h>
#include <net/if.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

static int check_drvinfo(const char *ifname, const char *expected)
{
	struct ifreq ifr;
	struct ethtool_drvinfo info;
	int fd;

	fd = socket(AF_INET, SOCK_DGRAM, 0);
	if (fd < 0)
		return -errno;
	memset(&ifr, 0, sizeof(ifr));
	memset(&info, 0, sizeof(info));
	info.cmd = ETHTOOL_GDRVINFO;
	strncpy(ifr.ifr_name, ifname, IFNAMSIZ - 1);
	ifr.ifr_data = (char *)&info;
	if (ioctl(fd, SIOCETHTOOL, &ifr) < 0) {
		int err = -errno;
		close(fd);
		return err;
	}
	close(fd);
	printf("ETHTOOL_GDRVINFO %s: driver=%s\n", ifname, info.driver);
	return strcmp(info.driver, expected) == 0 ? 0 : -EINVAL;
}

static int set_carrier(const char *ifname, uint8_t carrier)
{
	struct {
		struct nlmsghdr nh;
		struct ifinfomsg ifi;
		char attrbuf[64];
	} req;
	struct rtattr *rta;
	struct sockaddr_nl sa;
	struct {
		struct nlmsghdr nh;
		struct nlmsgerr err;
	} resp;
	int fd, idx;
	ssize_t n;

	idx = if_nametoindex(ifname);
	if (!idx)
		return -ENODEV;
	fd = socket(AF_NETLINK, SOCK_RAW, NETLINK_ROUTE);
	if (fd < 0)
		return -errno;
	memset(&req, 0, sizeof(req));
	req.nh.nlmsg_len = NLMSG_LENGTH(sizeof(struct ifinfomsg));
	req.nh.nlmsg_type = RTM_SETLINK;
	req.nh.nlmsg_flags = NLM_F_REQUEST | NLM_F_ACK;
	req.nh.nlmsg_seq = 1;
	req.ifi.ifi_family = AF_UNSPEC;
	req.ifi.ifi_index = idx;

	rta = (struct rtattr *)((char *)&req + NLMSG_ALIGN(req.nh.nlmsg_len));
	rta->rta_type = IFLA_CARRIER;
	rta->rta_len = RTA_LENGTH(sizeof(carrier));
	memcpy(RTA_DATA(rta), &carrier, sizeof(carrier));
	req.nh.nlmsg_len = NLMSG_ALIGN(req.nh.nlmsg_len) + RTA_ALIGN(rta->rta_len);

	memset(&sa, 0, sizeof(sa));
	sa.nl_family = AF_NETLINK;
	if (sendto(fd, &req, req.nh.nlmsg_len, 0, (struct sockaddr *)&sa, sizeof(sa)) < 0) {
		int err = -errno;
		close(fd);
		return err;
	}
	n = recv(fd, &resp, sizeof(resp), 0);
	close(fd);
	if (n < (ssize_t)sizeof(resp) || resp.nh.nlmsg_type != NLMSG_ERROR)
		return -EIO;
	return resp.err.error;
}

int main(int argc, char **argv)
{
	const char *ifname = argc > 1 ? argv[1] : "chk0";
	int ret;

	ret = check_drvinfo(ifname, "dummy");
	if (ret) {
		fprintf(stderr, "check_drvinfo failed: %d\n", ret);
		return 1;
	}
	ret = set_carrier(ifname, 0);
	if (ret) {
		fprintf(stderr, "set_carrier(0) failed: %d\n", ret);
		return 1;
	}
	{
		char path[128], buf[16] = {};
		FILE *fp;
		snprintf(path, sizeof(path), "/sys/class/net/%s/carrier", ifname);
		fp = fopen(path, "r");
		if (!fp || !fgets(buf, sizeof(buf), fp) || buf[0] != '0') {
			fprintf(stderr, "expected carrier 0, got '%s'\n", buf);
			if (fp) fclose(fp);
			return 1;
		}
		fclose(fp);
	}
	ret = set_carrier(ifname, 1);
	if (ret) {
		fprintf(stderr, "set_carrier(1) failed: %d\n", ret);
		return 1;
	}
	{
		char path[128], buf[16] = {};
		FILE *fp;
		snprintf(path, sizeof(path), "/sys/class/net/%s/carrier", ifname);
		fp = fopen(path, "r");
		if (!fp || !fgets(buf, sizeof(buf), fp) || buf[0] != '1') {
			fprintf(stderr, "expected carrier 1, got '%s'\n", buf);
			if (fp) fclose(fp);
			return 1;
		}
		fclose(fp);
	}
	printf("NET_CHECK_PASS %s\n", ifname);
	return 0;
}
