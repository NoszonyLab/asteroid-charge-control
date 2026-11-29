cmake_minimum_required(VERSION 3.16)

project(
	asteroid-charge-control
	VERSION 0.1.0
	DESCRIPTION "Charge limit for AsteroidOS"
)

find_package(ECM REQUIRED NO_MODULE)
find_package(AsteroidApp6 REQUIRED)

set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH} ${ASTEROID_MODULE_PATH})

include(FeatureSummary)
include(GNUInstallDirs)
include(Asteroid6CMakeSettings)
include(Asteroid6Translations)

add_subdirectory(src)

configure_file(
	${CMAKE_CURRENT_SOURCE_DIR}/asteroid-charge-control.in
	${CMAKE_BINARY_DIR}/asteroid-charge-control
	@ONLY
)

install(
	PROGRAMS ${CMAKE_BINARY_DIR}/asteroid-charge-control
	DESTINATION ${CMAKE_INSTALL_BINDIR}
)

build_translations(i18n)
generate_desktop(${CMAKE_SOURCE_DIR} asteroid-charge-control)

feature_summary(WHAT ALL FATAL_ON_MISSING_REQUIRED_PACKAGES)
